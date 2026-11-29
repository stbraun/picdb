// Command-line maintenance for PicDB (replaces scripts/update_picture_hashes.py).
//
//   picdb-tool hash-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                       [--path PATTERN] [--jobs N]
//   picdb-tool verify-hashes [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                            [--path PATTERN] [--jobs N]
//
// hash-all hashes the file of every picture (or of those whose path matches
// the SQL LIKE pattern) and stores the SHA-256. Unreadable files are skipped
// and listed.
//
// verify-hashes hashes the same files without storing anything and lists
// the pictures whose file differs from the stored hash (id, path) on
// stdout; unreadable files and pictures without a hash go to stderr. The
// exit status is 1 if modified pictures were found. Database settings are the app's (PicDB > Settings); arguments
// override them. The password comes from the Keychain entry the app stores,
// or PGPASSWORD, never from the command line.

import Foundation
import PicDBCore

@main
struct PicDBTool {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else { usage() }
        args.removeFirst()
        do {
            switch command {
            case "hash-all":
                try await hashAll(args)
            case "verify-hashes":
                if try await verifyHashes(args) == false { exit(1) }
            default:
                usage()
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            exit(1)
        }
    }

    static func usage() -> Never {
        fputs("""
            usage: picdb-tool hash-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
                                       [--path PATTERN] [--jobs N]
                   picdb-tool verify-hashes [DATABASE] [--user USER] [--host HOST] [--port PORT]
                                            [--path PATTERN] [--jobs N]

            """, stderr)
        exit(2)
    }

    struct Options {
        var parameters: DatabaseParameters
        var pattern = "%"
        var jobs = 4
    }

    /// Settings with the command-line overrides; sets up logging.
    static func options(_ args: [String]) throws -> Options {
        let configuration = try AppSettings.load()
        // Log to the app's log file; only warnings on the console.
        PicDBLogging.bootstrap(configuration.log)
        var options = Options(parameters: configuration.database)
        var iterator = args.makeIterator()
        func value() -> String {
            guard let value = iterator.next() else { usage() }
            return value
        }
        func number() -> Int {
            guard let number = Int(value()) else { usage() }
            return number
        }
        while let arg = iterator.next() {
            switch arg {
            case "--user": options.parameters.user = value()
            case "--host": options.parameters.host = value()
            case "--port": options.parameters.port = number()
            case "--path": options.pattern = value()
            case "--jobs": options.jobs = number()
            case "--help", "-h": usage()
            default:
                guard !arg.hasPrefix("-") else { usage() }
                options.parameters.name = arg
            }
        }
        return options
    }

    static func hashAll(_ args: [String]) async throws {
        let options = try options(args)
        let (parameters, pattern) = (options.parameters, options.pattern)
        print("Hashing pictures in \(parameters.name) (path LIKE '\(pattern)') ...")
        let (pathPattern, parallelism) = (pattern, options.jobs)
        let report = try await Repository.withRepository(parameters) { repo in
            try await repo.rehashPictures(pathPattern: pathPattern,
                                          parallelism: parallelism) { done, total in
                if done % 500 == 0 || done == total { print("  \(done) of \(total) files") }
            }
        }
        for (path, reason) in report.skipped.sorted(by: { $0.key < $1.key }) {
            fputs("Skipping \(path): \(reason)\n", stderr)
        }
        print("\(report.updated) pictures updated; \(report.skipped.count) files skipped.")
    }

    /// Returns false if modified pictures were found.
    static func verifyHashes(_ args: [String]) async throws -> Bool {
        let options = try options(args)
        let (pathPattern, parallelism) = (options.pattern, options.jobs)
        fputs("Verifying picture hashes in \(options.parameters.name) (path LIKE '\(pathPattern)') ...\n",
              stderr)
        let report = try await Repository.withRepository(options.parameters) { repo in
            try await repo.verifyPictureHashes(pathPattern: pathPattern,
                                               parallelism: parallelism) { done, total in
                if done % 500 == 0 || done == total { fputs("  \(done) of \(total) files\n", stderr) }
            }
        }
        for (path, reason) in report.unreadable.sorted(by: { $0.key < $1.key }) {
            fputs("Unreadable \(path): \(reason)\n", stderr)
        }
        for path in report.unhashed {
            fputs("No hash: \(path)\n", stderr)
        }
        for picture in report.modified {
            print("\(picture.id)\t\(picture.path)")
        }
        fputs("""
            \(report.modified.count) modified, \(report.verified) unchanged; \
            \(report.unhashed.count) without hash, \(report.unreadable.count) unreadable.

            """, stderr)
        return report.modified.isEmpty
    }
}
