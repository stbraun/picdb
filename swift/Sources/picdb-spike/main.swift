// Go/no-go spike probes (see docs/swift_migration_assessment.md, §4 and §7).
//
//   picdb-spike db  [--db NAME] [--limit N]
//       Connect with PostgresNIO, print counts and timings of typical reads.
//   picdb-spike psd [--db NAME] [--limit N] --out DIR [--python] [PATH ...]
//       Decode PSD/PSB files with ImageIO (paths given, or sampled from the
//       database) and write DIR/<n>-imageio.png. With --python, also render
//       them with the Python app's preview code and compare.
//   picdb-spike psd-compare DIR
//       Compare existing DIR/<n>-imageio.png with DIR/<n>-python.png.

import CoreGraphics
import Foundation
import ImageIO
import PicDBCore
import UniformTypeIdentifiers

@main
struct Spike {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else { usage() }
        args.removeFirst()
        do {
            switch command {
            case "db": try await dbProbe(Options(args))
            case "psd": try await psdProbe(Options(args))
            case "psd-compare":
                guard let dir = Options(args).positional.first else { usage() }
                try compare(in: URL(fileURLWithPath: dir))
            default: usage()
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            exit(1)
        }
    }

    static func usage() -> Never {
        fputs("""
            usage: picdb-spike db  [--db NAME] [--limit N]
                   picdb-spike psd [--db NAME] [--limit N] --out DIR [--python] [PATH ...]
                   picdb-spike psd-compare DIR

            """, stderr)
        exit(2)
    }

    // MARK: Database probe

    static func dbProbe(_ options: Options) async throws {
        let params = try options.databaseParameters()
        let limit = options.int("limit") ?? 500
        print("database \(params.name) as \(params.user)@\(params.host):\(params.port)")
        try await Repository.withRepository(params) { repo in
            let (pictures, tags, groups) = try await timed("counts") {
                (try await repo.numberOfPictures(), try await repo.numberOfTags(),
                 try await repo.numberOfGroups())
            }
            print("  \(pictures) pictures, \(tags) tags, \(groups) groups")
            let allTags = try await timed("all tags") { try await repo.retrieveAllTags() }
            print("  \(allTags.count) tags, \(allTags.filter { $0.parentID == nil }.count) roots")
            let allGroups = try await timed("all groups") { try await repo.retrieveAllGroups() }
            print("  \(allGroups.count) groups")
            let paths = try await timed("all picture paths") {
                try await repo.retrieveAllPicturePaths()
            }
            print("  \(paths.count) paths")
            let filtered = try await timed("filtered pictures, limit \(limit), with tags") {
                try await repo.retrieveFilteredPictures(limit: limit)
            }
            let tagged = filtered.filter { !$0.tags.isEmpty }.count
            print("  \(filtered.count) pictures, \(tagged) with tags")
            // Order-sensitive fingerprint, comparable with the Python layer.
            let idSum = filtered.reduce(0) { $0 + $1.id }
            let tagSum = filtered.reduce(0) { $0 + $1.tags.reduce(0) { $0 + $1.id } }
            let head = filtered.prefix(5).map { String($0.id) }.joined(separator: ",")
            print("  fingerprint: n=\(filtered.count) ids=\(idSum) tags=\(tagSum) head=\(head)")
        }
    }

    // MARK: PSD probe

    static func psdProbe(_ options: Options) async throws {
        guard let outPath = options.value("out") else { usage() }
        let out = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        var paths = options.positional
        if paths.isEmpty {
            let params = try options.databaseParameters()
            let limit = options.int("limit") ?? 20
            paths = try await Repository.withRepository(params) { repo in
                try await repo.retrievePicturePaths(withExtensions: ["psd", "psb"], limit: limit)
            }
            print("sampled \(paths.count) PSD/PSB paths from \(params.name)")
        }

        var list = ""
        var times = ""
        for (index, path) in paths.enumerated() {
            let name = String(format: "%03d", index)
            list += "\(name)\t\(path)\n"
            let url = URL(fileURLWithPath: path)
            let start = ContinuousClock.now
            do {
                let info = try ImageLoading.info(for: url)
                let image = try ImageLoading.displayImage(at: url)
                try writePNG(image, to: out.appendingPathComponent("\(name)-imageio.png"))
                let seconds = (ContinuousClock.now - start).seconds
                times += "\(name)\t\(String(format: "%.3f", seconds))\tok\n"
                print("\(name) ok \(String(format: "%.2fs", seconds)) "
                      + "\(info.pixelWidth ?? 0)x\(info.pixelHeight ?? 0) "
                      + "\(info.bitsPerComponent ?? 0)-bit \(info.colorModel ?? "?") "
                      + "\(info.profileName ?? "no profile")  \(path)")
            } catch {
                times += "\(name)\t0\terror: \(error)\n"
                print("\(name) FAILED \(error)")
            }
        }
        try list.write(to: out.appendingPathComponent("list.tsv"), atomically: true, encoding: .utf8)
        try times.write(to: out.appendingPathComponent("imageio_times.tsv"),
                        atomically: true, encoding: .utf8)

        if options.flag("python") {
            try runPythonReference(out)
            try compare(in: out)
        }
    }

    /// Run swift/Scripts/psd_reference.py via pipenv from the repository root.
    static func runPythonReference(_ dir: URL) throws {
        let repoRoot = URL(fileURLWithPath: #filePath)  // swift/Sources/picdb-spike/main.swift
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["pipenv", "run", "python",
                             "swift/Scripts/psd_reference.py", dir.path]
        process.currentDirectoryURL = repoRoot
        var environment = ProcessInfo.processInfo.environment
        environment["PIPENV_VERBOSITY"] = "-1"
        process.environment = environment
        print("rendering Python references ...")
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SpikeError("psd_reference.py exited with \(process.terminationStatus)")
        }
    }

    // MARK: Comparison

    /// Mean absolute RGB difference (0-255) and share of clearly differing
    /// pixels, both images rendered on white into sRGB at the same size.
    static func compare(in dir: URL) throws {
        let list = try String(contentsOf: dir.appendingPathComponent("list.tsv"), encoding: .utf8)
        let imageioTimes = try loadTimes(dir.appendingPathComponent("imageio_times.tsv"))
        let pythonTimes = try loadTimes(dir.appendingPathComponent("python_times.tsv"))
        print("\nidx  verdict   meanΔ  >24Δ%  size(imageio / python)       t(imageio / python)  path")
        var verdicts: [String: Int] = [:]
        for line in list.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            let (name, path) = (parts[0], parts[1])
            let times = String(format: "%5.2fs / %5.2fs",
                               imageioTimes[name] ?? 0, pythonTimes[name] ?? 0)
            let swiftURL = dir.appendingPathComponent("\(name)-imageio.png")
            let pythonURL = dir.appendingPathComponent("\(name)-python.png")
            guard let a = try? ImageLoading.displayImage(at: swiftURL) else {
                record("NO-SWIFT", name, "", times, path, &verdicts); continue
            }
            guard let b = try? ImageLoading.displayImage(at: pythonURL) else {
                record("NO-PYTHON", name, "", times, path, &verdicts); continue
            }
            let sizes = "\(a.width)x\(a.height) / \(b.width)x\(b.height)"
            let aspectA = Double(a.width) / Double(a.height)
            let aspectB = Double(b.width) / Double(b.height)
            guard abs(aspectA - aspectB) < 0.01 else {
                record("SHAPE", name, sizes, times, path, &verdicts); continue
            }
            let scale = min(1, 512 / Double(max(b.width, b.height)))
            let width = max(1, Int(Double(b.width) * scale))
            let height = max(1, Int(Double(b.height) * scale))
            let pa = ImageLoading.renderSRGB(a, width: width, height: height)
            let pb = ImageLoading.renderSRGB(b, width: width, height: height)
            var total = 0
            var differing = 0
            for pixel in stride(from: 0, to: pa.count, by: 4) {
                var pixelMax = 0
                for channel in 0..<3 {
                    let delta = abs(Int(pa[pixel + channel]) - Int(pb[pixel + channel]))
                    total += delta
                    pixelMax = max(pixelMax, delta)
                }
                if pixelMax > 24 { differing += 1 }
            }
            let mean = Double(total) / Double(width * height * 3)
            let share = 100 * Double(differing) / Double(width * height)
            let verdict = mean < 3 && share < 1 ? "SAME" : (mean < 8 ? "CLOSE" : "DIFFERENT")
            record(verdict, name, String(format: "%5.1f  %5.1f  ", mean, share) + sizes,
                   times, path, &verdicts)
        }
        print("\nsummary: " + verdicts.sorted { $0.key < $1.key }
            .map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    }

    static func record(_ verdict: String, _ name: String, _ detail: String, _ times: String,
                       _ path: String, _ verdicts: inout [String: Int]) {
        verdicts[verdict, default: 0] += 1
        let padded = detail.padding(toLength: 41, withPad: " ", startingAt: 0)
        print("\(name)  \(verdict.padding(toLength: 9, withPad: " ", startingAt: 0)) "
              + "\(padded)\(times)  \(path)")
    }

    static func loadTimes(_ url: URL) throws -> [String: Double] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var result: [String: Double] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            if parts.count >= 2, let seconds = Double(parts[1]) { result[String(parts[0])] = seconds }
        }
        return result
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw SpikeError("cannot create \(url.path)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw SpikeError("cannot write \(url.path)")
        }
    }

    static func timed<T>(_ label: String, _ body: () async throws -> T) async rethrows -> T {
        let start = ContinuousClock.now
        let result = try await body()
        let millis = String(format: "%8.1f ms", (ContinuousClock.now - start).seconds * 1000)
        print(label.padding(toLength: 45, withPad: " ", startingAt: 0) + millis)
        return result
    }
}

struct SpikeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Minimal `--key value`, `--flag` and positional argument parsing.
struct Options {
    private(set) var values: [String: String] = [:]
    private(set) var flags: Set<String> = []
    private(set) var positional: [String] = []
    private static let flagNames: Set<String> = ["python"]

    init(_ args: [String]) {
        var iterator = args.makeIterator()
        while let arg = iterator.next() {
            if arg.hasPrefix("--") {
                let key = String(arg.dropFirst(2))
                if Self.flagNames.contains(key) {
                    flags.insert(key)
                } else if let value = iterator.next() {
                    values[key] = value
                }
            } else {
                positional.append(arg)
            }
        }
    }

    func value(_ key: String) -> String? { values[key] }
    func int(_ key: String) -> Int? { values[key].flatMap(Int.init) }
    func flag(_ key: String) -> Bool { flags.contains(key) }

    /// Configured parameters, with the database name optionally overridden.
    func databaseParameters() throws -> DatabaseParameters {
        var params = try AppConfiguration.load().database
        if let name = value("db") { params.name = name }
        return params
    }
}

extension Duration {
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
