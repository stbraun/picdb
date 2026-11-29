// Command-line maintenance for PicDB (replaces scripts/update_picture_hashes.py).
//
//   picdb-tool hash-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                       [--path PATTERN] [--jobs N]
//
// hash-all hashes the file of every picture (or of those whose path matches
// the SQL LIKE pattern) and stores the SHA-256. Unreadable files are skipped
// and listed. Database settings come from the configuration file, like the
// app; arguments override them. The password comes from the configuration
// or PGPASSWORD, never from the command line.

import Foundation
import PicDBCore

@main
struct PicDBTool {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first, command == "hash-all" else { usage() }
        args.removeFirst()
        do {
            try await hashAll(args)
        } catch {
            fputs("error: \(error)\n", stderr)
            exit(1)
        }
    }

    static func usage() -> Never {
        fputs("""
            usage: picdb-tool hash-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
                                       [--path PATTERN] [--jobs N]

            """, stderr)
        exit(2)
    }

    static func hashAll(_ args: [String]) async throws {
        let configuration = try AppConfiguration.load()
        // Log to the app's log file; only warnings on the console.
        PicDBLogging.bootstrap(configuration.log)
        var parameters = configuration.database
        var pattern = "%"
        var jobs = 4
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
            case "--user": parameters.user = value()
            case "--host": parameters.host = value()
            case "--port": parameters.port = number()
            case "--path": pattern = value()
            case "--jobs": jobs = number()
            case "--help", "-h": usage()
            default:
                guard !arg.hasPrefix("-") else { usage() }
                parameters.name = arg
            }
        }
        print("Hashing pictures in \(parameters.name) (path LIKE '\(pattern)') ...")
        let (pathPattern, parallelism) = (pattern, jobs)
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
}
