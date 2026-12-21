// libpq's password file (~/.pgpass, or the file named by PGPASSFILE), so
// PicDB, picdb-tool and the tests find a password where psql does. Same
// rules as libpq: https://www.postgresql.org/docs/current/libpq-pgpass.html

import Foundation
import Logging

public enum PasswordFile {
    /// PGPASSFILE, else ~/.pgpass; nil without either variable.
    public static func path(environment: [String: String]) -> String? {
        if let file = environment["PGPASSFILE"], !file.isEmpty { return file }
        return environment["HOME"].map { ($0 as NSString).appendingPathComponent(".pgpass") }
    }

    /// The password of the first line matching the connection, if any.
    /// Like libpq, a file that is not a regular file or that group or
    /// others may access is ignored, with a warning.
    public static func password(for parameters: DatabaseParameters, inFileAt path: String,
                                logger: Logger = Logger(label: "picdb.db")) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil  // no file: nothing to say
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            logger.warning("Password file \(path) is not a plain file; ignored")
            return nil
        }
        let mode = (attributes[.posixPermissions] as? Int) ?? 0
        guard mode & 0o077 == 0 else {
            logger.warning("""
                Password file \(path) has group or world access; ignored. \
                Restrict it with chmod 600.
                """)
            return nil
        }
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else {
            logger.warning("Password file \(path) cannot be read; ignored")
            return nil
        }
        return password(for: parameters, inContents: contents)
    }

    /// The password of the first line `host:port:database:user:password`
    /// matching the connection; `*` matches anything in the first four
    /// fields, `\:` and `\\` stand for `:` and `\`, lines starting with `#`
    /// are comments. Host and port compare as written, as in libpq
    /// (`localhost` does not match `127.0.0.1`).
    static func password(for parameters: DatabaseParameters, inContents contents: String)
        -> String? {
        let wanted = [parameters.host, String(parameters.port), parameters.name, parameters.user]
        for line in contents.split(omittingEmptySubsequences: true,
                                   whereSeparator: \.isNewline) {
            let line = line.hasSuffix("\r") ? line.dropLast() : line
            guard !line.hasPrefix("#"), let fields = fields(of: line) else { continue }
            guard zip(fields.prefix(4), wanted).allSatisfy({ $0 == "*" || $0 == $1 }) else {
                continue
            }
            return fields[4].isEmpty ? nil : fields[4]
        }
        return nil
    }

    /// The five fields of a line, unescaped; nil if it has fewer. The
    /// password is the rest of the line, colons included.
    private static func fields(of line: Substring) -> [String]? {
        var fields: [String] = []
        var current = ""
        var escaped = false
        for character in line {
            if escaped {
                current.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == ":" && fields.count < 4 {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        guard fields.count == 4 else { return nil }
        return fields + [current]
    }
}
