// Command-line maintenance for PicDB (replaces scripts/update_picture_hashes.py).
//
//   picdb-tool hash-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                       [--path PATTERN] [--jobs N]
//   picdb-tool verify-hashes [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                            [--path PATTERN] [--jobs N]
//   picdb-tool measure-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                          [--path PATTERN] [--jobs N] [--missing]
//   picdb-tool recognize-text [DATABASE] [--user USER] [--host HOST] [--port PORT]
//                             [--path PATTERN] [--jobs N]
//
// hash-all hashes the file of every picture (or of those whose path matches
// the SQL LIKE pattern) and stores the SHA-256. Unreadable files are skipped
// and listed.
//
// verify-hashes hashes the same files without storing anything and lists
// the pictures whose file differs from the stored hash (id, path) on
// stdout; unreadable files and pictures without a hash go to stderr. The
// exit status is 1 if modified pictures were found.
//
// measure-all stores the file size and picture size (width x height) of
// every picture (or of those whose path matches), for pictures registered
// before PicDB stored them; with --missing only of pictures without them.
// Unreadable files are skipped and listed. The database needs
// scripts/migrate_picture_properties.sql.
//
// recognize-text recognizes the text in every local image (or in those whose
// path matches) and stores it for the filter field Text. Pictures whose file
// was analyzed before and has not changed are skipped, so an interrupted run
// continues where it stopped. Unreadable files are skipped and listed. The
// database needs scripts/migrate_picture_text.sql.
//
// --path takes an SQL LIKE pattern for the stored path (% any characters,
// _ one character), e.g. '/Volumes/pics/2024/%' for a folder and its
// subfolders; the default % selects all pictures.
//
// Database settings are the app's (PicDB > Settings); arguments
// override them. The password comes from the Keychain entry the app stores,
// PGPASSWORD or ~/.pgpass, never from the command line.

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
            case "measure-all":
                try await measureAll(args)
            case "recognize-text":
                try await recognizeText(args)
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
                   picdb-tool measure-all [DATABASE] [--user USER] [--host HOST] [--port PORT]
                                          [--path PATTERN] [--jobs N] [--missing]
                   picdb-tool recognize-text [DATABASE] [--user USER] [--host HOST] [--port PORT]
                                             [--path PATTERN] [--jobs N]

            options:
              DATABASE        database name; default: the app's settings
              --user, --host, --port
                              connection; default: the app's settings
              --path PATTERN  only pictures whose stored path matches PATTERN, an SQL
                              LIKE pattern: % matches any characters, _ one character,
                              anything else only itself. Default: % (all pictures).
                              Quote it for the shell. Examples:
                                --path '/Volumes/pics/2024/%'   a folder and its subfolders
                                --path '%.png'                  all PNG files
                                --path '/Volumes/pics/a.jpg'    one file
              --jobs N        files processed in parallel (default 4)
              --missing       measure-all: only pictures without sizes

            """, stderr)
        exit(2)
    }

    struct Options {
        var parameters: DatabaseParameters
        var pattern = "%"
        var jobs = 4
        /// measure-all: only pictures without sizes.
        var missing = false
    }

    /// Settings with the command-line overrides; sets up logging.
    static func options(_ args: [String]) async throws -> Options {
        let configuration = try AppSettings.load()
        // Log to the app's log file; only warnings on the console.
        PicDBLogging.bootstrap(configuration.log)
        var options = Options(parameters: configuration.database)
        var iterator = args.makeIterator()
        var named = false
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
            case "--missing": options.missing = true
            case "--help", "-h": usage()
            default:
                guard !arg.hasPrefix("-"), !named else { usage() }
                guard !arg.contains("/") else {
                    fputs("""
                        error: "\(arg)" is not a database name. To select pictures by \
                        path, use --path PATTERN (an SQL LIKE pattern, e.g. '/Volumes/pics/%').

                        """, stderr)
                    exit(2)
                }
                options.parameters.name = arg
                named = true
            }
        }
        // The pool hides why a connection fails; ask once without it.
        try await Repository.checkConnection(options.parameters)
        return options
    }

    static func hashAll(_ args: [String]) async throws {
        let options = try await options(args)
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

    static func measureAll(_ args: [String]) async throws {
        let options = try await options(args)
        let (pathPattern, parallelism, missing) = (options.pattern, options.jobs, options.missing)
        print("""
            Measuring \(missing ? "unmeasured " : "")pictures in \(options.parameters.name) \
            (path LIKE '\(pathPattern)') ...
            """)
        let report = try await Repository.withRepository(options.parameters) { repo in
            try await repo.measurePictures(pathPattern: pathPattern, onlyMissing: missing,
                                           parallelism: parallelism) { done, total in
                if done % 500 == 0 || done == total { print("  \(done) of \(total) files") }
            }
        }
        if report.tableMissing {
            fputs("""
                error: the database lacks the table picture_properties. Run \
                scripts/migrate_picture_properties.sql on it first.

                """, stderr)
            exit(1)
        }
        for (path, reason) in report.skipped.sorted(by: { $0.key < $1.key }) {
            fputs("Skipping \(path): \(reason)\n", stderr)
        }
        print("\(report.updated) pictures updated; \(report.skipped.count) files skipped.")
    }

    static func recognizeText(_ args: [String]) async throws {
        let options = try await options(args)
        let (pathPattern, parallelism) = (options.pattern, options.jobs)
        print("""
            Recognizing text in pictures of \(options.parameters.name) \
            (path LIKE '\(pathPattern)') ...
            """)
        let report = try await Repository.withRepository(options.parameters) { repo in
            try await repo.recognizeText(pathPattern: pathPattern,
                                         parallelism: parallelism) { done, total in
                // Reported in steps of total / 200; print about every 5 %.
                let step = max(1, total / 200)
                if done == total || done * 20 / total != (done - step) * 20 / total {
                    print("  \(done) of \(total) files")
                }
            }
        }
        if report.tableMissing {
            fputs("""
                error: the database lacks the table picture_text. Run \
                scripts/migrate_picture_text.sql on it first.

                """, stderr)
            exit(1)
        }
        for (path, reason) in report.skipped.sorted(by: { $0.key < $1.key }) {
            fputs("Skipping \(path): \(reason)\n", stderr)
        }
        print("\(report.scanned) pictures analyzed; \(report.skipped.count) files skipped.")
    }

    /// Returns false if modified pictures were found.
    static func verifyHashes(_ args: [String]) async throws -> Bool {
        let options = try await options(args)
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
