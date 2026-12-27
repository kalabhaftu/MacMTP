import Foundation
import CKalam

public enum KalamError: Error, LocalizedError {
    case deviceNotConnected
    case transferFailed(String)
    case operationFailed(String)
    case invalidResponse
    case serializationError
    case operationInProgress
    case timedOut(String)
    case invalidPath(String)
    case itemAlreadyExists(String)
    case operationNotReconciled(String)
    case nativeOperationFailed(operation: String, errorType: String?, message: String)

    public var errorDescription: String? {
        switch self {
        case .deviceNotConnected:
            return "No MTP device connected, or device is busy."
        case .transferFailed(let msg):
            return "File transfer failed: \(msg)"
        case .operationFailed(let msg):
            return "MTP operation failed: \(msg)"
        case .invalidResponse:
            return "Received an invalid or malformed response from the MTP subsystem."
        case .serializationError:
            return "Failed to serialize input arguments for the MTP subsystem."
        case .operationInProgress:
            return "Another MTP operation is currently in progress."
        case .timedOut(let msg):
            return "MTP operation timed out: \(msg)"
        case .invalidPath(let msg):
            return "Invalid path: \(msg)"
        case .itemAlreadyExists(let name):
            return "A file or folder named \"\(name)\" already exists in this directory."
        case .operationNotReconciled(let operation):
            return "The MTP device accepted \(operation), but the directory did not confirm the change. Refresh and try again."
        case .nativeOperationFailed(let operation, let errorType, let message):
            let detail = message.isEmpty ? "The MTP subsystem returned no error details." : message
            if let errorType, !errorType.isEmpty {
                return "MTP \(operation) failed (\(errorType)): \(detail)"
            }
            return "MTP \(operation) failed: \(detail)"
        }
    }
}

func isTransferStorageFull(_ error: Error) -> Bool {
    if let recoveryFailure = error as? TransferDirectoryRecoveryFailure {
        return isTransferStorageFull(recoveryFailure.underlying)
    }
    if case .nativeOperationFailed(_, let errorType, _) = error as? KalamError {
        return errorType == "ErrorStorageFull"
    }
    let nsError = error as NSError
    return nsError.domain == NSCocoaErrorDomain
        && nsError.code == NSFileWriteOutOfSpaceError
}

private func isClosedMTPSession(_ error: KalamError) -> Bool {
    switch error {
    case .nativeOperationFailed(_, _, let message), .operationFailed(let message), .transferFailed(let message):
        return message.localizedCaseInsensitiveContains("SessionNotOpen")
            || message.localizedCaseInsensitiveContains("session not open")
            || message.localizedCaseInsensitiveContains("device is not open")
    default:
        return false
    }
}

func isMTPTransportFailure(_ error: Error) -> Bool {
    if let recoveryFailure = error as? TransferDirectoryRecoveryFailure {
        return isMTPTransportFailure(recoveryFailure.underlying)
    }
    if isMTPCancellationRecoveryFailure(error) {
        return true
    }
    guard let kalamError = error as? KalamError else { return false }
    if isClosedMTPSession(kalamError) { return true }

    switch kalamError {
    case .deviceNotConnected, .timedOut:
        return true
    case .transferFailed(let message), .operationFailed(let message):
        let normalized = message.lowercased()
        return normalized.contains("transaction id mismatch")
            || normalized.contains("libusb")
            || normalized.contains("device is not open")
            || normalized.contains("no mtp device")
            || normalized.contains("errormtpdetectfailed")
            || normalized.contains("timed out")
            || normalized.contains("eof")
            || normalized.contains("end of file")
            || normalized.contains("got type")
            || normalized.contains("malformed")
            || normalized.contains("sessionalreadyopened")
            || normalized.contains("session already open")
            || normalized.contains("broken pipe")
            || normalized.contains("device disconnected")
    case .nativeOperationFailed(_, let errorType, let message):
        let normalized = "\(errorType ?? "") \(message)".lowercased()
        return normalized.contains("transaction id mismatch")
            || normalized.contains("libusb")
            || normalized.contains("device is not open")
            || normalized.contains("no mtp device")
            || normalized.contains("errormtpdetectfailed")
            || normalized.contains("timed out")
            || normalized.contains("eof")
            || normalized.contains("end of file")
            || normalized.contains("got type")
            || normalized.contains("malformed")
            || normalized.contains("sessionalreadyopened")
            || normalized.contains("session already open")
            || normalized.contains("broken pipe")
            || normalized.contains("device disconnected")
    default:
        return false
    }
}

func shouldRecoverMTPDirectoryCreation(_ error: Error) -> Bool {
    guard case .nativeOperationFailed(let operation, let errorType, let message) = error as? KalamError else {
        return false
    }
    guard operation.localizedCaseInsensitiveContains("make_directory")
        || operation.localizedCaseInsensitiveContains("create_directory") else {
        return false
    }

    let isDeviceLockedError = errorType.map {
        $0.localizedCaseInsensitiveCompare("ErrorDeviceLocked") == .orderedSame
    } ?? false
    return isDeviceLockedError || message.localizedCaseInsensitiveContains("device is not open")
}

func isMTPDeviceUnavailable(_ error: Error) -> Bool {
    let normalized = error.localizedDescription.lowercased()
    if normalized.contains("opening mtp device"),
       normalized.contains("libusb_error_") {
        return false
    }
    return normalized.contains("no mtp device")
        || normalized.contains("no mtp devices found")
        || normalized.contains("no mtp device matched")
        || normalized.contains("no device found")
        || normalized.contains("mtp detect failed")
        || normalized.contains("errormtpdetectfailed")
        || normalized.contains("libusb_error_no_device")
        || normalized.contains("libusb_error_not_found")
}

func isMTPCancellationRecoveryFailure(_ error: Error) -> Bool {
    let message = error.localizedDescription.lowercased()
    return message.contains("cancellation recovery failed")
        || message.contains("cancellation requires reconnect")
}

func shouldPresentAsCancelledAfterRecoveryFailure(_ error: Error, cancelRequested: Bool) -> Bool {
    cancelRequested && isMTPCancellationRecoveryFailure(error)
}

func shouldAutomaticallyReconnectMTP(_ error: Error) -> Bool {
    if isMTPCancellationRecoveryFailure(error) {
        return true
    }
    return isMTPTransportFailure(error) && !isMTPTransferCancellation(error)
}

func shouldSignalNativeCancellation(after error: Error) -> Bool {
    guard let kalamError = error as? KalamError else { return false }
    if case .timedOut = kalamError { return true }
    return false
}

func transferActivityExpired(lastActivity: UInt64, now: UInt64, timeout: UInt64) -> Bool {
    now >= lastActivity && now - lastActivity >= timeout
}

func transferActivityAdvanced(previousPayload: String?, currentPayload: String) -> Bool {
    previousPayload != currentPayload
}

func nativeTransferCanFinish(nativeReturned: Bool, hasResult: Bool) -> Bool {
    nativeReturned && hasResult
}

struct DoneOperationActivity: Sendable {
    private(set) var operationID: String?
    private(set) var hasStarted = false
    private(set) var queuedAt: UInt64?
    private(set) var lastActivity: UInt64?

    mutating func begin(operationID: String, at timestamp: UInt64) {
        self.operationID = operationID
        hasStarted = false
        queuedAt = timestamp
        lastActivity = nil
    }

    @discardableResult
    mutating func markStarted(operationID: String, at timestamp: UInt64) -> Bool {
        guard self.operationID == operationID else { return false }
        hasStarted = true
        lastActivity = timestamp
        return true
    }

    @discardableResult
    mutating func record(operationID: String, at timestamp: UInt64) -> Bool {
        guard hasStarted, self.operationID == operationID else { return false }
        lastActivity = timestamp
        return true
    }

    func hasBeenIdle(operationID: String, now: UInt64, timeout: UInt64) -> Bool {
        guard hasStarted,
              self.operationID == operationID,
              let lastActivity else { return false }
        return transferActivityExpired(lastActivity: lastActivity, now: now, timeout: timeout)
    }

    func hasWaitedToStartTooLong(operationID: String, now: UInt64, timeout: UInt64) -> Bool {
        guard !hasStarted,
              self.operationID == operationID,
              let queuedAt else { return false }
        return transferActivityExpired(lastActivity: queuedAt, now: now, timeout: timeout)
    }

    mutating func timeoutIfExpired(
        operationID: String,
        now: UInt64,
        timeout: UInt64,
        includeQueueWait: Bool
    ) -> Bool {
        let expired = hasBeenIdle(operationID: operationID, now: now, timeout: timeout)
            || (includeQueueWait
                && hasWaitedToStartTooLong(operationID: operationID, now: now, timeout: timeout))
        if expired {
            clear()
        }
        return expired
    }

    mutating func clear() {
        operationID = nil
        hasStarted = false
        queuedAt = nil
        lastActivity = nil
    }
}

func shouldReportMTPTransportFailure(_ error: Error, connectionIsActive: Bool) -> Bool {
    if isMTPTransferCancellation(error) {
        return false
    }
    return !isMTPTransportFailure(error) || connectionIsActive
}

func shouldDeferMTPConnectionFailureReport(_ error: Error, retryPending: Bool) -> Bool {
    retryPending
        && isMTPTransportFailure(error)
        && !isMTPDeviceUnavailable(error)
}

// Match maxNativeInputJSONBytes in Kalam. Count escaped JSON bytes, not characters.
func batchFileExistencePaths(storageId: UInt32, paths: [String], maxEncodedBytes: Int = 1 << 20) throws -> [[String]] {
    guard !paths.isEmpty else { return [] }
    let encoder = JSONEncoder()
    let emptyInputSize = try encoder.encode(FileExistsInput(storageId: storageId, Files: [])).count
    var batches: [[String]] = []
    var current: [String] = []
    var currentSize = emptyInputSize

    for path in paths {
        let pathSize = try encoder.encode(path).count
        guard emptyInputSize + pathSize <= maxEncodedBytes else {
            throw KalamError.invalidPath("A file path is too large to check on the MTP device.")
        }
        if !current.isEmpty && currentSize + 1 + pathSize > maxEncodedBytes {
            batches.append(current)
            current = []
            currentSize = emptyInputSize
        }
        currentSize += pathSize + (current.isEmpty ? 0 : 1)
        current.append(path)
    }

    if !current.isEmpty { batches.append(current) }
    return batches
}

struct FileExistsInput: Encodable {
    let storageId: UInt32
    let Files: [String]
}

func isMTPTransferCancellation(_ error: Error) -> Bool {
    guard case .nativeOperationFailed(_, let errorType, let message) = error as? KalamError else {
        return false
    }
    let normalized = "\(errorType ?? "") \(message)".lowercased()
    return normalized.contains("errortransfercancelled") || normalized.contains("transfer cancelled")
}

func shouldRetryMTPDirectory(_ error: Error) -> Bool {
    guard let kalamError = error as? KalamError else { return false }
    if isClosedMTPSession(kalamError) { return false }

    switch kalamError {
    case .nativeOperationFailed(_, let errorType, let message):
        let normalized = "\(errorType ?? "") \(message)".lowercased()
        return normalized.contains("errorlistdirectory")
            || normalized.contains("busy")
            || normalized.contains("lock")
    case .operationFailed(let message):
        let normalized = message.lowercased()
        return normalized.contains("list directory")
            || normalized.contains("busy")
            || normalized.contains("lock")
    default:
        return false
    }
}

private func nativeOperationError(
    operation: String,
    errorType: String?,
    message: String?,
    fallback: String
) -> KalamError {
    let detail = message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return .nativeOperationFailed(
        operation: operation,
        errorType: errorType?.trimmingCharacters(in: .whitespacesAndNewlines),
        message: detail.isEmpty ? fallback : detail
    )
}

func nativeErrorType(for error: Error) -> String {
    if let recoveryFailure = error as? TransferDirectoryRecoveryFailure {
        return nativeErrorType(for: recoveryFailure.underlying)
    }
    guard let kalamError = error as? KalamError else {
        return String(describing: type(of: error))
    }

    switch kalamError {
    case .nativeOperationFailed(_, let errorType, _):
        if let errorType, !errorType.isEmpty { return errorType }
        return "unknown"
    case .deviceNotConnected: return "device_not_connected"
    case .transferFailed: return "transfer_failed"
    case .operationFailed: return "operation_failed"
    case .invalidResponse: return "invalid_response"
    case .serializationError: return "serialization_error"
    case .operationInProgress: return "operation_in_progress"
    case .timedOut: return "timed_out"
    case .invalidPath: return "invalid_path"
    case .itemAlreadyExists: return "item_already_exists"
    case .operationNotReconciled: return "operation_not_reconciled"
    }
}

func validateSimpleMTPResult(
    _ result: GoSimpleResult,
    operation: String,
    fallback: String
) throws {
    let errorMessage = result.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let errorType = result.errorType?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard errorMessage.isEmpty, errorType?.isEmpty != false else {
        throw nativeOperationError(
            operation: operation,
            errorType: errorType,
            message: errorMessage,
            fallback: fallback
        )
    }
    guard result.data == true else {
        throw nativeOperationError(
            operation: operation,
            errorType: errorType,
            message: nil,
            fallback: fallback
        )
    }
}

func normalizedMTPChildName(_ name: String) throws -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          trimmed != ".",
          trimmed != "..",
          !trimmed.contains("/"),
          !trimmed.contains("\\") else {
        throw KalamError.invalidPath("A file or folder name must not be empty or contain path separators.")
    }
    return trimmed
}

func decodeMTPTransferCompletion(_ json: String) -> Result<Void, Error> {
    guard let data = json.data(using: .utf8),
          let response = try? JSONDecoder().decode(GoTransferCompletionResponse.self, from: data) else {
        return .failure(KalamError.invalidResponse)
    }
    if let message = response.error, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return .failure(nativeOperationError(
            operation: "transfer",
            errorType: response.errorType,
            message: message,
            fallback: "The transfer failed."
        ))
    }
    if response.errorType?.isEmpty == false || response.data != true {
        return .failure(nativeOperationError(
            operation: "transfer",
            errorType: response.errorType,
            message: response.error,
            fallback: "The transfer returned an incomplete completion response."
        ))
    }
    return .success(())
}

func decodeMTPPreprocessCallback(_ json: String) throws -> GoTransferPreprocessData {
    guard let data = json.data(using: .utf8) else {
        throw KalamError.invalidResponse
    }
    guard let response = try? JSONDecoder().decode(GoPreprocessResult.self, from: data) else {
        throw KalamError.invalidResponse
    }
    let errorMessage = response.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard errorMessage.isEmpty, response.errorType?.isEmpty != false else {
        throw nativeOperationError(
            operation: "transfer_preprocess",
            errorType: response.errorType,
            message: errorMessage,
            fallback: "The transfer preprocess callback reported an error."
        )
    }
    guard let payload = response.data else {
        throw KalamError.invalidResponse
    }
    return payload
}

func decodeMTPProgressCallback(_ json: String) throws -> GoTransferProgressInfo {
    guard let data = json.data(using: .utf8) else {
        throw KalamError.invalidResponse
    }
    guard let response = try? JSONDecoder().decode(GoProgressResult.self, from: data) else {
        throw KalamError.invalidResponse
    }
    let errorMessage = response.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard errorMessage.isEmpty, response.errorType?.isEmpty != false else {
        throw nativeOperationError(
            operation: "transfer_progress",
            errorType: response.errorType,
            message: errorMessage,
            fallback: "The transfer progress callback reported an error."
        )
    }
    guard let payload = response.data else {
        throw KalamError.invalidResponse
    }
    return payload
}


final class KalamRegistry: @unchecked Sendable {
    static let shared = KalamRegistry()
    private let lock = NSLock()

    private var doneContinuation: CheckedContinuation<String, Error>?
    private var doneOperationID: String?
    private var doneActivity = DoneOperationActivity()
    private var transferContinuation: CheckedContinuation<Void, Error>?
    private var transferOperationID: String?
    private var transferLastActivity: UInt64?
    private var transferLastActivityPayload: String?
    private var transferResult: Result<Void, Error>?
    private var transferNativeReturned = false
    
    private var preprocessCallback: ((String) -> Void)?
    private var progressCallback: ((String) -> Void)?
    private var transferDoneCallback: ((String) -> Void)?

    // Production uses `shared`; internal initialization keeps callback lifecycle tests isolated.
    init() {}

    func setDoneContinuation(_ continuation: CheckedContinuation<String, Error>, operationID: String) {
        lock.lock()
        if doneContinuation != nil {
            lock.unlock()
            continuation.resume(throwing: KalamError.operationInProgress)
            return
        }
        doneContinuation = continuation
        doneOperationID = operationID
        doneActivity.begin(
            operationID: operationID,
            at: DispatchTime.now().uptimeNanoseconds
        )
        lock.unlock()
    }

    func markDoneOperationStarted(operationID: String) -> Bool {
        lock.lock()
        let started = doneActivity.markStarted(
            operationID: operationID,
            at: DispatchTime.now().uptimeNanoseconds
        )
        lock.unlock()
        return started
    }

    @discardableResult
    func recordDoneActivity(operationID: String) -> Bool {
        lock.lock()
        let recorded = doneActivity.record(
            operationID: operationID,
            at: DispatchTime.now().uptimeNanoseconds
        )
        lock.unlock()
        return recorded
    }

    @discardableResult
    func timeoutDoneIfExpired(
        operationID: String,
        timeout nanoseconds: UInt64,
        includeQueueWait: Bool,
        error: Error
    ) -> Bool {
        lock.lock()
        guard doneOperationID == operationID,
              let continuation = doneContinuation,
              doneActivity.timeoutIfExpired(
                operationID: operationID,
                now: DispatchTime.now().uptimeNanoseconds,
                timeout: nanoseconds,
                includeQueueWait: includeQueueWait
              ) else {
            lock.unlock()
            return false
        }
        doneContinuation = nil
        doneOperationID = nil
        lock.unlock()
        continuation.resume(throwing: error)
        return true
    }

    func setTransferCallbacks(
        continuation: CheckedContinuation<Void, Error>,
        operationID: String,
        preprocess: @escaping (String) -> Void,
        progress: @escaping (String) -> Void,
        done: @escaping (String) -> Void
    ) {
        lock.lock()
        guard doneContinuation == nil, transferContinuation == nil else {
            lock.unlock()
            continuation.resume(throwing: KalamError.operationInProgress)
            return
        }
        transferContinuation = continuation
        transferOperationID = operationID
        transferLastActivity = DispatchTime.now().uptimeNanoseconds
        transferLastActivityPayload = nil
        transferResult = nil
        transferNativeReturned = false
        preprocessCallback = preprocess
        progressCallback = progress
        transferDoneCallback = done
        lock.unlock()
    }

    func resolveDone(with json: String) {
        lock.lock()
        guard callbackMatches(json, expected: doneOperationID) else {
            lock.unlock()
            return
        }
        let continuation = doneContinuation
        doneContinuation = nil
        doneOperationID = nil
        doneActivity.clear()
        let transferCallback = continuation == nil ? transferDoneCallback : nil
        lock.unlock()
        if let continuation {
            continuation.resume(returning: json)
        } else {
            // Existing Kalam builds report transfer failures through the command
            // callback. Route that payload to the active transfer instead of
            // dropping it and leaving the transfer continuation wedged.
            transferCallback?(json)
        }
    }

    func rejectDone(with error: Error) {
        lock.lock()
        let continuation = doneContinuation
        doneContinuation = nil
        doneOperationID = nil
        doneActivity.clear()
        lock.unlock()
        continuation?.resume(throwing: error)
    }

    @discardableResult
    func timeoutDone(operationID: String, error: Error) -> Bool {
        lock.lock()
        guard doneOperationID == operationID,
              let continuation = doneContinuation else {
            lock.unlock()
            return false
        }
        doneContinuation = nil
        doneOperationID = nil
        doneActivity.clear()
        lock.unlock()
        continuation.resume(throwing: error)
        return true
    }

    func failTransfer(with error: Error) {
        finishTransfer(with: .failure(error))
    }

    func finishTransfer(with result: Result<Void, Error>) {
        lock.lock()
        guard transferContinuation != nil else {
            lock.unlock()
            return
        }
        if transferResult == nil {
            transferResult = result
        }
        let completion = takeFinishedTransferLocked()
        lock.unlock()
        resumeTransfer(completion)
    }

    func nativeTransferDidReturn(operationID: String) {
        lock.lock()
        guard transferOperationID == operationID else {
            lock.unlock()
            return
        }
        transferNativeReturned = true
        let completion = takeFinishedTransferLocked()
        lock.unlock()
        resumeTransfer(completion)
    }

    private func takeFinishedTransferLocked() -> (CheckedContinuation<Void, Error>, Result<Void, Error>)? {
        guard nativeTransferCanFinish(nativeReturned: transferNativeReturned, hasResult: transferResult != nil),
              let continuation = transferContinuation,
              let result = transferResult else { return nil }
        transferContinuation = nil
        transferOperationID = nil
        transferLastActivity = nil
        transferLastActivityPayload = nil
        transferResult = nil
        transferNativeReturned = false
        preprocessCallback = nil
        progressCallback = nil
        transferDoneCallback = nil
        return (continuation, result)
    }

    private func resumeTransfer(_ completion: (CheckedContinuation<Void, Error>, Result<Void, Error>)?) {
        guard let (continuation, result) = completion else { return }
        switch result {
        case .success:
            continuation.resume(returning: ())
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func transferHasBeenIdle(operationID: String, for nanoseconds: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard transferOperationID == operationID,
              let lastActivity = transferLastActivity else { return false }
        let now = DispatchTime.now().uptimeNanoseconds
        return transferActivityExpired(lastActivity: lastActivity, now: now, timeout: nanoseconds)
    }

    func triggerPreprocess(_ json: String) {
        let cb: ((String) -> Void)?
        lock.lock()
        guard callbackMatches(json, expected: transferOperationID) else {
            lock.unlock()
            return
        }
        if transferActivityAdvanced(previousPayload: transferLastActivityPayload, currentPayload: json) {
            transferLastActivity = DispatchTime.now().uptimeNanoseconds
            transferLastActivityPayload = json
        }
        cb = preprocessCallback
        lock.unlock()
        cb?(json)
    }

    func triggerProgress(_ json: String) {
        let cb: ((String) -> Void)?
        lock.lock()
        guard callbackMatches(json, expected: transferOperationID) else {
            lock.unlock()
            return
        }
        if transferActivityAdvanced(previousPayload: transferLastActivityPayload, currentPayload: json) {
            transferLastActivity = DispatchTime.now().uptimeNanoseconds
            transferLastActivityPayload = json
        }
        cb = progressCallback
        lock.unlock()
        cb?(json)
    }

    func triggerTransferDone(_ json: String) {
        let cb: ((String) -> Void)?
        lock.lock()
        guard callbackMatches(json, expected: transferOperationID) else {
            lock.unlock()
            return
        }
        transferLastActivity = DispatchTime.now().uptimeNanoseconds
        cb = transferDoneCallback
        lock.unlock()
        cb?(json)
    }
}

private struct NativeOperationEnvelope: Decodable {
    let operationId: String?
}

private func callbackMatches(_ json: String, expected: String?) -> Bool {
    guard let expected else { return false }
    guard let data = json.data(using: .utf8),
          let envelope = try? JSONDecoder().decode(NativeOperationEnvelope.self, from: data),
          let actual = envelope.operationId else {
        return true
    }
    return actual == expected
}

private let bounceQueue = DispatchQueue(label: "com.macmtp.callback-bounce", qos: .userInitiated)

final class FIFOOperationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var occupied = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var waitingCount: Int {
        lock.withLock { waiters.count }
    }

    func enter() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if occupied {
                waiters.append(continuation)
                lock.unlock()
            } else {
                occupied = true
                lock.unlock()
                continuation.resume()
            }
        }
    }

    func leave() {
        lock.lock()
        guard !waiters.isEmpty else {
            occupied = false
            lock.unlock()
            return
        }
        let continuation = waiters.removeFirst()
        lock.unlock()
        continuation.resume()
    }
}

@_cdecl("macMTP_done_callback")
public func macMTP_done_callback(jsonPtr: UnsafeMutablePointer<CChar>?) {
    guard let jsonPtr = jsonPtr else { return }
    let json = String(cString: jsonPtr)
    free(jsonPtr)
    bounceQueue.async {
        KalamRegistry.shared.resolveDone(with: json)
    }
}

@_cdecl("macMTP_activity_callback")
public func macMTP_activity_callback(operationIDPtr: UnsafeMutablePointer<CChar>?) {
    guard let operationIDPtr = operationIDPtr else { return }
    let operationID = String(cString: operationIDPtr)
    free(operationIDPtr)
    bounceQueue.async {
        KalamRegistry.shared.recordDoneActivity(operationID: operationID)
    }
}

@_cdecl("macMTP_preprocess_callback")
public func macMTP_preprocess_callback(jsonPtr: UnsafeMutablePointer<CChar>?) {
    guard let jsonPtr = jsonPtr else { return }
    let json = String(cString: jsonPtr)
    free(jsonPtr)
    bounceQueue.async {
        KalamRegistry.shared.triggerPreprocess(json)
    }
}

@_cdecl("macMTP_progress_callback")
public func macMTP_progress_callback(jsonPtr: UnsafeMutablePointer<CChar>?) {
    guard let jsonPtr = jsonPtr else { return }
    let json = String(cString: jsonPtr)
    free(jsonPtr)
    bounceQueue.async {
        KalamRegistry.shared.triggerProgress(json)
    }
}

@_cdecl("macMTP_transfer_done_callback")
public func macMTP_transfer_done_callback(jsonPtr: UnsafeMutablePointer<CChar>?) {
    guard let jsonPtr = jsonPtr else { return }
    let json = String(cString: jsonPtr)
    free(jsonPtr)
    bounceQueue.async {
        KalamRegistry.shared.triggerTransferDone(json)
    }
}


public actor KalamBridge {
    public static let shared = KalamBridge()

    private let jsonDecoder: JSONDecoder
    private let mtpQueue: DispatchQueue
    private let operationGate: FIFOOperationGate
    private let doneCallbackTimeoutNanoseconds: UInt64

    init(
        operationGate: FIFOOperationGate = FIFOOperationGate(),
        doneCallbackTimeoutNanoseconds: UInt64 = 60_000_000_000
    ) {
        self.jsonDecoder = JSONDecoder()
        self.mtpQueue = DispatchQueue(label: "com.macmtp.kalam", qos: .userInitiated)
        self.operationGate = operationGate
        self.doneCallbackTimeoutNanoseconds = doneCallbackTimeoutNanoseconds
    }

    private func beginOperation() async {
        await operationGate.enter()
    }

    private func endOperation() {
        operationGate.leave()
    }

    nonisolated func beginTransfer() {
        BeginTransfer()
    }

    nonisolated func cancelTransfer() {
        CancelTransfer()
    }

    private static let callbackTimeoutNanoseconds: UInt64 = 60_000_000_000

    private func waitForTransferActivity(operationName: String, operationID: String) async throws -> Void {
        while true {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if KalamRegistry.shared.transferHasBeenIdle(
                operationID: operationID,
                for: Self.callbackTimeoutNanoseconds
            ) {
                throw KalamError.timedOut(operationName)
            }
        }
    }

    private func waitForDone(operationName: String, startOperation: @escaping @Sendable (String) -> Void) async throws -> String {
        let operationID = UUID().uuidString
        let timeout = doneCallbackTimeoutNanoseconds
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                    KalamRegistry.shared.setDoneContinuation(continuation, operationID: operationID)
                    startOperation(operationID)
                }
            }
            if operationName == "list_directory" || operationName == "dispose" {
                group.addTask {
                    while true {
                        try await Task.sleep(nanoseconds: min(1_000_000_000, timeout))
                        let error = KalamError.timedOut(operationName)
                        if KalamRegistry.shared.timeoutDoneIfExpired(
                            operationID: operationID,
                            timeout: timeout,
                            includeQueueWait: operationName != "dispose",
                            error: error
                        ) {
                            throw error
                        }
                    }
                }
            } else {
                group.addTask {
                    while true {
                        try await Task.sleep(nanoseconds: timeout)
                        let error = KalamError.timedOut(operationName)
                        if KalamRegistry.shared.timeoutDone(operationID: operationID, error: error) {
                            throw error
                        }
                    }
                }
            }
            defer { group.cancelAll() }

            do {
                return try await group.next()!
            } catch {
                KalamRegistry.shared.rejectDone(with: error)
                throw error
            }
        }
    }


    internal func executeMTP<T: Decodable>(
        operationName: String,
        _ operation: @escaping @Sendable () -> Void
    ) async throws -> T {
        try Task.checkCancellation()
        await beginOperation()
        defer { endOperation() }
        try Task.checkCancellation()

        let jsonString = try await waitForDone(operationName: operationName) { operationID in
            self.mtpQueue.async {
                guard KalamRegistry.shared.markDoneOperationStarted(operationID: operationID) else { return }
                var id = operationID.utf8CString
                id.withUnsafeMutableBufferPointer { buffer in
                    SetOperationID(buffer.baseAddress)
                }
                operation()
            }
        }
        try Task.checkCancellation()
        return try decodeResponse(jsonString, operation: operationName)
    }

    internal func executeMTPWithInput<T: Decodable, I: Encodable>(
        operationName: String,
        _ input: I,
        _ operation: @escaping @Sendable (UnsafeMutablePointer<CChar>?) -> Void
    ) async throws -> T {
        try Task.checkCancellation()
        let inputData = try JSONEncoder().encode(input)
        guard let inputJson = String(data: inputData, encoding: .utf8) else {
            throw KalamError.serializationError
        }

        await beginOperation()
        defer { endOperation() }
        try Task.checkCancellation()

        let jsonString = try await waitForDone(operationName: operationName) { operationID in
            self.mtpQueue.async {
                guard KalamRegistry.shared.markDoneOperationStarted(operationID: operationID) else { return }
                var cInput = inputJson.utf8CString
                cInput.withUnsafeMutableBufferPointer { buffer in
                    var id = operationID.utf8CString
                    id.withUnsafeMutableBufferPointer { idBuffer in
                        SetOperationID(idBuffer.baseAddress)
                    }
                    operation(buffer.baseAddress)
                }
            }
        }
        try Task.checkCancellation()
        return try decodeResponse(jsonString, operation: operationName)
    }

    private func decodeResponse<T: Decodable>(_ json: String, operation: String) throws -> T {
        if let errResp = try? jsonDecoder.decode(GoErrorResponse.self, from: json.data(using: .utf8) ?? Data()),
           (errResp.error?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || errResp.errorType?.isEmpty == false) {
            throw nativeOperationError(
                operation: operation,
                errorType: errResp.errorType,
                message: errResp.error,
                fallback: "The MTP subsystem returned an error without details."
            )
        }

        do {
            return try jsonDecoder.decode(T.self, from: json.data(using: .utf8) ?? Data())
        } catch {
            throw nativeOperationError(
                operation: operation,
                errorType: nil,
                message: nil,
                fallback: "The MTP subsystem returned an invalid response."
            )
        }
    }


    public func initialize(selector: MTPDeviceSelector) async throws -> GoDeviceInfoData {
        let result: GoDeviceInfoResult = try await executeMTPWithInput(operationName: "initialize", selector) { input in
            Initialize(input)
        }
        guard let data = result.data else {
            throw nativeOperationError(
                operation: "initialize",
                errorType: result.errorType,
                message: result.error,
                fallback: "The initialize response did not include device data."
            )
        }
        return data
    }

    public func discoverMTPDevices() async throws -> [MTPDeviceSelector] {
        let result: GoMTPDevicesResult = try await executeMTP(operationName: "discover_mtp_devices") {
            DiscoverMTPDevices()
        }
        return result.data.map {
            MTPDeviceSelector(
                vendorId: $0.vendorId,
                productId: $0.productId,
                serialNumber: $0.serialNumber,
                manufacturer: $0.manufacturer ?? "",
                model: $0.model ?? ""
            )
        }
    }

    public func fetchStorages() async throws -> [GoStorageData] {
        let result: GoStoragesResult = try await executeMTP(operationName: "fetch_storages") {
            FetchStorages()
        }
        return result.data
    }

    public func listDirectory(
        storageId: UInt32,
        path: String,
        recursive: Bool = false,
        skipHidden: Bool = false
    ) async throws -> [GoFileInfo] {
        struct WalkInput: Encodable {
            let storageId: UInt32
            let fullPath: String
            let recursive: Bool
            let skipDisallowedFiles: Bool
            let skipHiddenFiles: Bool
        }

        let input = WalkInput(
            storageId: storageId,
            fullPath: path,
            recursive: recursive,
            skipDisallowedFiles: true,
            skipHiddenFiles: skipHidden
        )

        let result: GoWalkResult = try await executeMTPWithInput(operationName: "list_directory", input) { inputJson in
            Walk(inputJson)
        }
        return result.data
    }

    public func makeDirectory(storageId: UInt32, path: String) async throws -> UInt32? {
        struct MakeDirectoryInput: Encodable {
            let storageId: UInt32
            let fullPath: String
        }

        let input = MakeDirectoryInput(storageId: storageId, fullPath: path)
        let result: GoSimpleResult = try await executeMTPWithInput(operationName: "make_directory", input) { inputJson in
            MakeDirectory(inputJson)
        }
        try validateSimpleMTPResult(
            result,
            operation: "make_directory",
            fallback: "The MTP subsystem did not confirm directory creation."
        )
        return result.objectId
    }

    public func deleteFiles(storageId: UInt32, paths: [String]) async throws {
        struct DeleteFileInput: Encodable {
            let storageId: UInt32
            let Files: [String]
        }

        let input = DeleteFileInput(storageId: storageId, Files: paths)
        let result: GoSimpleResult = try await executeMTPWithInput(operationName: "delete_files", input) { inputJson in
            DeleteFile(inputJson)
        }
        try validateSimpleMTPResult(
            result,
            operation: "delete_files",
            fallback: "The MTP subsystem did not confirm deletion."
        )
    }

    public func renameFile(storageId: UInt32, path: String, newName: String) async throws -> UInt32? {
        struct RenameFileInput: Encodable {
            let storageId: UInt32
            let fullPath: String
            let newFileName: String
        }

        let input = RenameFileInput(storageId: storageId, fullPath: path, newFileName: newName)
        let result: GoSimpleResult = try await executeMTPWithInput(operationName: "rename_file", input) { inputJson in
            RenameFile(inputJson)
        }
        try validateSimpleMTPResult(
            result,
            operation: "rename_file",
            fallback: "The MTP subsystem did not confirm renaming."
        )
        return result.objectId
    }

    public func checkFilesExist(storageId: UInt32, paths: [String]) async throws -> [Bool] {
        var results: [Bool] = []
        results.reserveCapacity(paths.count)
        for batch in try batchFileExistencePaths(storageId: storageId, paths: paths) {
            let input = FileExistsInput(storageId: storageId, Files: batch)
            let result: GoFileExistsResult = try await executeMTPWithInput(operationName: "check_files_exist", input) { inputJson in
                FileExists(inputJson)
            }
            guard result.data.count == batch.count else {
                throw nativeOperationError(
                    operation: "check_files_exist",
                    errorType: nil,
                    message: "Expected \(batch.count) results but received \(result.data.count).",
                    fallback: "The file-existence response was incomplete."
                )
            }

            var existenceByPath: [String: Bool] = [:]
            for entry in result.data {
                existenceByPath[entry.fullpath] = entry.exists
            }
            for path in batch {
                guard let exists = existenceByPath[path] else { throw KalamError.invalidResponse }
                results.append(exists)
            }
        }
        return results
    }

    public func uploadFiles(
        storageId: UInt32,
        sources: [String],
        destination: String,
        onPreprocess: @escaping @Sendable (GoTransferPreprocessData) -> Void,
        onProgress: @escaping @Sendable (GoTransferProgressInfo) -> Void
    ) async throws {
        struct UploadFilesInput: Encodable {
            let storageId: UInt32
            let sources: [String]
            let destination: String
            let preprocessFiles: Bool
        }

        let input = UploadFilesInput(
            storageId: storageId,
            sources: sources,
            destination: destination,
            preprocessFiles: false
        )

        let inputData = try JSONEncoder().encode(input)
        guard let inputJson = String(data: inputData, encoding: .utf8) else {
            throw KalamError.serializationError
        }

        await beginOperation()
        defer { endOperation() }

        let operationID = UUID().uuidString

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    KalamRegistry.shared.setTransferCallbacks(
                        continuation: continuation,
                        operationID: operationID,
                        preprocess: { json in
                            do {
                                onPreprocess(try decodeMTPPreprocessCallback(json))
                            } catch {
                                self.cancelTransfer()
                                KalamRegistry.shared.failTransfer(with: error)
                            }
                        },
                        progress: { json in
                            do {
                                onProgress(try decodeMTPProgressCallback(json))
                            } catch {
                                self.cancelTransfer()
                                KalamRegistry.shared.failTransfer(with: error)
                            }
                        },
                        done: { json in
                            KalamRegistry.shared.finishTransfer(with: decodeMTPTransferCompletion(json))
                        }
                    )

                    self.beginTransfer()

                    self.mtpQueue.async {
                        var id = operationID.utf8CString
                        id.withUnsafeMutableBufferPointer { buffer in
                            SetOperationID(buffer.baseAddress)
                        }
                        var cInput = inputJson.utf8CString
                        cInput.withUnsafeMutableBufferPointer { buffer in
                            UploadFiles(buffer.baseAddress)
                        }
                        KalamRegistry.shared.nativeTransferDidReturn(operationID: operationID)
                    }
                }
            }
            group.addTask {
                try await self.waitForTransferActivity(operationName: "upload", operationID: operationID)
            }
            defer { group.cancelAll() }

            do {
                _ = try await group.next()!
            } catch {
                KalamRegistry.shared.failTransfer(with: error)
                if shouldSignalNativeCancellation(after: error) {
                    cancelTransfer()
                }
                throw error
            }
        }
    }

    public func downloadFiles(
        storageId: UInt32,
        sources: [String],
        destination: String,
        onPreprocess: @escaping @Sendable (GoTransferPreprocessData) -> Void,
        onProgress: @escaping @Sendable (GoTransferProgressInfo) -> Void
    ) async throws {
        struct DownloadFilesInput: Encodable {
            let storageId: UInt32
            let sources: [String]
            let destination: String
            let preprocessFiles: Bool
        }

        let input = DownloadFilesInput(
            storageId: storageId,
            sources: sources,
            destination: destination,
            preprocessFiles: false
        )

        let inputData = try JSONEncoder().encode(input)
        guard let inputJson = String(data: inputData, encoding: .utf8) else {
            throw KalamError.serializationError
        }

        await beginOperation()
        defer { endOperation() }

        let operationID = UUID().uuidString

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    KalamRegistry.shared.setTransferCallbacks(
                        continuation: continuation,
                        operationID: operationID,
                        preprocess: { json in
                            do {
                                onPreprocess(try decodeMTPPreprocessCallback(json))
                            } catch {
                                self.cancelTransfer()
                                KalamRegistry.shared.failTransfer(with: error)
                            }
                        },
                        progress: { json in
                            do {
                                onProgress(try decodeMTPProgressCallback(json))
                            } catch {
                                self.cancelTransfer()
                                KalamRegistry.shared.failTransfer(with: error)
                            }
                        },
                        done: { json in
                            KalamRegistry.shared.finishTransfer(with: decodeMTPTransferCompletion(json))
                        }
                    )

                    self.beginTransfer()

                    self.mtpQueue.async {
                        var id = operationID.utf8CString
                        id.withUnsafeMutableBufferPointer { buffer in
                            SetOperationID(buffer.baseAddress)
                        }
                        var cInput = inputJson.utf8CString
                        cInput.withUnsafeMutableBufferPointer { buffer in
                            DownloadFiles(buffer.baseAddress)
                        }
                        KalamRegistry.shared.nativeTransferDidReturn(operationID: operationID)
                    }
                }
            }
            group.addTask {
                try await self.waitForTransferActivity(operationName: "download", operationID: operationID)
            }
            defer { group.cancelAll() }

            do {
                _ = try await group.next()!
            } catch {
                KalamRegistry.shared.failTransfer(with: error)
                if shouldSignalNativeCancellation(after: error) {
                    cancelTransfer()
                }
                throw error
            }
        }
    }

    func walk(storageId: UInt32, path: String, recursive: Bool, skipHidden: Bool) async throws -> [GoFileInfo] {
        return try await listDirectory(
            storageId: storageId,
            path: path,
            recursive: recursive,
            skipHidden: skipHidden
        )
    }

    internal func executeMTPCleanup(_ operation: @escaping @Sendable () -> Void) async throws {
        // Cleanup must outlive cancellation of the task that opened the handle.
        let cleanup = Task {
            let _: GoSimpleResult = try await self.executeMTP(operationName: "dispose", operation)
        }
        try await cleanup.value
    }

    public func dispose() async throws {
        try await executeMTPCleanup { Dispose() }
    }

}
