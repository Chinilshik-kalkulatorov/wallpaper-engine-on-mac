import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A value bound to a statement or read from a row.
enum SQLValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    static func optional(_ value: String?) -> SQLValue { value.map { .text($0) } ?? .null }
    static func optional(_ value: Int64?) -> SQLValue { value.map { .integer($0) } ?? .null }
    static func optional(_ value: Int?) -> SQLValue { value.map { .integer(Int64($0)) } ?? .null }
    static func optional(_ value: Double?) -> SQLValue { value.map { .real($0) } ?? .null }
    static func bool(_ value: Bool) -> SQLValue { .integer(value ? 1 : 0) }
    static func int(_ value: Int) -> SQLValue { .integer(Int64(value)) }
}

struct SQLRow {
    let index: [String: Int]
    let values: [SQLValue]

    subscript(_ name: String) -> SQLValue {
        guard let position = index[name] else { return .null }
        return values[position]
    }

    func string(_ name: String) -> String? {
        switch self[name] {
        case .text(let text): return text
        case .integer(let number): return String(number)
        default: return nil
        }
    }

    func int(_ name: String) -> Int64? {
        switch self[name] {
        case .integer(let number): return number
        case .real(let number): return Int64(exactly: number.rounded())
        case .text(let text): return Int64(text)
        default: return nil
        }
    }

    func double(_ name: String) -> Double? {
        switch self[name] {
        case .integer(let number): return Double(number)
        case .real(let number): return number
        default: return nil
        }
    }

    func bool(_ name: String) -> Bool { (int(name) ?? 0) != 0 }
}

/// A thin wrapper over one SQLite connection. Not thread-safe by itself: `LibraryStore` serialises
/// every use with its lock.
final class SQLiteDatabase {
    private var handle: OpaquePointer?
    private var transactionDepth = 0
    let path: String

    init(path: String) throws {
        self.path = path
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &connection, flags, nil)
        guard code == SQLITE_OK, let connection else {
            let message = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            if let connection { sqlite3_close_v2(connection) }
            throw LibraryError.database("cannot open \(path): \(message)")
        }
        handle = connection
        sqlite3_busy_timeout(connection, 10_000)
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    private func failure(_ what: String) -> LibraryError {
        let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed"
        return .database("\(what): \(message)")
    }

    /// Runs statements that take no parameters and return nothing.
    func exec(_ sql: String) throws {
        guard let handle else { throw LibraryError.database("the database is closed") }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if code != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "error \(code)"
            sqlite3_free(errorMessage)
            throw LibraryError.database(message)
        }
    }

    /// `exec` for a statement that SQLite may answer with BUSY without calling the busy handler
    /// (switching the journal mode is one): it is tried again for up to `seconds`.
    func execRetryingWhileBusy(_ sql: String, seconds: Double = 10) throws {
        guard let handle else { throw LibraryError.database("the database is closed") }
        var waited = 0.0
        while true {
            var errorMessage: UnsafeMutablePointer<CChar>?
            let code = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
            let message = errorMessage.map { String(cString: $0) } ?? "error \(code)"
            sqlite3_free(errorMessage)
            if code == SQLITE_OK { return }
            let primary = code & 0xFF
            guard primary == SQLITE_BUSY || primary == SQLITE_LOCKED, waited < seconds else {
                throw LibraryError.database(message)
            }
            usleep(50_000)
            waited += 0.05
        }
    }

    private func prepare(_ sql: String, _ parameters: [SQLValue]) throws -> OpaquePointer {
        guard let handle else { throw LibraryError.database("the database is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw failure("cannot prepare a statement")
        }
        for (offset, value) in parameters.enumerated() {
            let position = Int32(offset + 1)
            let code: Int32
            switch value {
            case .null: code = sqlite3_bind_null(statement, position)
            case .integer(let number): code = sqlite3_bind_int64(statement, position, number)
            case .real(let number): code = sqlite3_bind_double(statement, position, number)
            case .text(let text): code = sqlite3_bind_text(statement, position, text, -1, sqliteTransient)
            case .blob(let data):
                code = data.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, position, buffer.baseAddress, Int32(buffer.count), sqliteTransient)
                }
            }
            guard code == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw failure("cannot bind parameter \(offset + 1)")
            }
        }
        return statement
    }

    /// Runs one statement and returns the number of rows it changed.
    @discardableResult
    func run(_ sql: String, _ parameters: [SQLValue] = []) throws -> Int {
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            if code != SQLITE_ROW { throw failure("statement failed") }
        }
        return Int(sqlite3_changes(handle))
    }

    func query(_ sql: String, _ parameters: [SQLValue] = []) throws -> [SQLRow] {
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        let columnCount = Int(sqlite3_column_count(statement))
        var index: [String: Int] = [:]
        for column in 0..<columnCount {
            if let name = sqlite3_column_name(statement, Int32(column)) {
                index[String(cString: name)] = column
            }
        }
        var rows: [SQLRow] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw failure("query failed") }
            var values: [SQLValue] = []
            values.reserveCapacity(columnCount)
            for column in 0..<columnCount {
                let position = Int32(column)
                switch sqlite3_column_type(statement, position) {
                case SQLITE_INTEGER: values.append(.integer(sqlite3_column_int64(statement, position)))
                case SQLITE_FLOAT: values.append(.real(sqlite3_column_double(statement, position)))
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(statement, position) {
                        values.append(.text(String(cString: text)))
                    } else {
                        values.append(.null)
                    }
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, position))
                    if let bytes = sqlite3_column_blob(statement, position), count > 0 {
                        values.append(.blob(Data(bytes: bytes, count: count)))
                    } else {
                        values.append(.blob(Data()))
                    }
                default: values.append(.null)
                }
            }
            rows.append(SQLRow(index: index, values: values))
        }
        return rows
    }

    func scalarInt(_ sql: String, _ parameters: [SQLValue] = []) throws -> Int64? {
        guard let row = try query(sql, parameters).first, let value = row.values.first else { return nil }
        switch value {
        case .integer(let number): return number
        case .real(let number): return Int64(exactly: number.rounded())
        case .text(let text): return Int64(text)
        default: return nil
        }
    }

    var lastInsertRowID: Int64 { handle.map { sqlite3_last_insert_rowid($0) } ?? 0 }

    /// Runs `body` in a transaction; a nested call becomes a savepoint. A throw rolls back.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        let depth = transactionDepth
        let savepoint = "sp\(depth)"
        if depth == 0 {
            try exec("BEGIN IMMEDIATE")
        } else {
            try exec("SAVEPOINT \(savepoint)")
        }
        transactionDepth += 1
        do {
            let result = try body()
            transactionDepth -= 1
            if depth == 0 {
                do {
                    try exec("COMMIT")
                } catch {
                    try? exec("ROLLBACK")
                    throw error
                }
            } else {
                try exec("RELEASE \(savepoint)")
            }
            return result
        } catch {
            transactionDepth = depth
            if depth == 0 {
                try? exec("ROLLBACK")
            } else {
                try? exec("ROLLBACK TO \(savepoint)")
                try? exec("RELEASE \(savepoint)")
            }
            throw error
        }
    }

    static var libraryVersion: String { String(cString: sqlite3_libversion()) }
}
