import Testing
import Sentry
@testable import macmtp

private func hangEvent(mechanism: String) -> Event {
    let event = Event(level: .error)
    let exception = Exception(value: "App hanging", type: "App Hanging")
    exception.mechanism = Mechanism(type: mechanism)
    event.exceptions = [exception]
    return event
}

@Test
func liveHangEnrichmentPreservesEventIdentityGroupingAndExistingContext() {
    let diagnostics = HangDiagnostics()
    diagnostics.setConnected(true)
    let event = hangEvent(mechanism: "AppHang")
    event.fingerprint = ["existing", "group"]
    event.tags = ["existing": "tag"]
    event.context = ["existing": ["keep": true], "macmtp_hang": ["keep": 42]]
    let exception = event.exceptions?.first

    let prepared = ErrorLogger.prepareEventForSending(event, diagnostics: diagnostics)
    #expect(prepared === event)
    #expect(prepared.exceptions?.first === exception)
    #expect(prepared.fingerprint == ["existing", "group"])
    #expect(prepared.tags?["existing"] == "tag")
    #expect(prepared.tags?["hang_diagnostic_source"] == "sentry_watchdog")
    #expect(prepared.context?["existing"]?["keep"] as? Bool == true)
    #expect(prepared.context?["macmtp_hang"]?["keep"] as? Int == 42)
    #expect(prepared.context?["macmtp_hang"]?["last_known_connected"] as? Bool == true)
}

@Test
func historicalMetricKitHangsNeverReceiveCurrentRuntimeState() {
    let diagnostics = HangDiagnostics()
    diagnostics.setConnected(true)
    let event = hangEvent(mechanism: "mx_hang_diagnostic")
    event.releaseName = "com.macmtp.app@1.7.5+21"
    event.context = ["os": ["version": "recorded-version"]]
    event.fingerprint = ["recorded-group"]

    let prepared = ErrorLogger.prepareEventForSending(event, diagnostics: diagnostics)
    #expect(prepared.tags?["hang_diagnostic_source"] == "apple_metrickit")
    #expect(prepared.context?["macmtp_hang"] == nil)
    #expect(prepared.context?["os"]?["version"] as? String == "recorded-version")
    #expect(prepared.releaseName == "com.macmtp.app@1.7.5+21")
    #expect(prepared.fingerprint == ["recorded-group"])
}

@Test
func unrelatedEventsAreNotChangedByHangEnrichment() {
    let event = Event(level: .error)
    #expect(ErrorLogger.prepareEventForSending(event) === event)
    #expect(event.context == nil)
    #expect(event.tags == nil)
    let nativeError = hangEvent(mechanism: "generic")
    #expect(ErrorLogger.prepareEventForSending(nativeError) === nativeError)
    #expect(nativeError.context == nil)
    #expect(nativeError.tags == nil)
}

@Test
func sentryDSNValidationRequiresSecureCompleteEndpoint() {
    #expect(ErrorLogger.isValidDSN("https://public-key@example.ingest.sentry.io/12345"))
    #expect(!ErrorLogger.isValidDSN("http://public-key@example.ingest.sentry.io/12345"))
    #expect(!ErrorLogger.isValidDSN("https://example.ingest.sentry.io/12345"))
    #expect(!ErrorLogger.isValidDSN("https://public-key@example.ingest.sentry.io/project"))
}

@Test
func errorReportingSanitizesLocalPaths() {
    let input = "Failed at /Users/alice/Documents/private.txt and /Volumes/Phone/DCIM/photo.jpg"
    let sanitized = ErrorLogger.sanitize(input)

    #expect(!sanitized.contains("alice"))
    #expect(!sanitized.contains("Phone"))
    #expect(sanitized == "Failed at <redacted-path> and <redacted-path>")
}

@Test
func errorReportingSanitizesMTPPaths() {
    let sanitized = ErrorLogger.sanitize("MTP path=/storage/emulated/0/DCIM/photo.jpg")
    #expect(!sanitized.contains("/storage/emulated/0"))
    #expect(sanitized.contains("<redacted-path>"))
}

@Test
func testReportResultsExplainTransportAcceptance() {
    #expect(TestReportResult.accepted.message == "Test report accepted by Sentry.")
    #expect(TestReportResult.rejected(statusCode: 403).message.contains("HTTP 403"))
    #expect(TestReportResult.unavailable.message == "Test report could not reach Sentry.")
}

@Test
func expectedMTPStatesAreNotReportedAsErrors() {
    #expect(!ErrorLogger.shouldReport(KalamError.deviceNotConnected))
    #expect(ErrorLogger.shouldReport(KalamError.operationInProgress))
    #expect(!ErrorLogger.shouldReport(KalamError.operationFailed("no MTP devices found")))
    #expect(ErrorLogger.shouldReport(KalamError.operationFailed("transaction ID mismatch")))
}

@Test
func nonErrorMessagesStayBreadcrumbsInsteadOfCreatingIssues() {
    #expect(!ErrorLogger.shouldCaptureMessage(.debug))
    #expect(!ErrorLogger.shouldCaptureMessage(.info))
    #expect(!ErrorLogger.shouldCaptureMessage(.warning))
    #expect(ErrorLogger.shouldCaptureMessage(.error))
    #expect(ErrorLogger.shouldCaptureMessage(.fatal))
}

@Test
func transportFailureClassificationKeepsContentionSeparateFromBrokenSessions() {
    #expect(!isMTPTransportFailure(KalamError.operationInProgress))
    #expect(isMTPTransportFailure(KalamError.deviceNotConnected))
    #expect(isMTPTransportFailure(KalamError.operationFailed("transaction ID mismatch: got 7, expected 6")))
    #expect(isMTPTransportFailure(KalamError.transferFailed("libusb: device disconnected")))
    #expect(isMTPTransportFailure(KalamError.nativeOperationFailed(
        operation: "discover_mtp_devices",
        errorType: "ErrorGeneral",
        message: "MTP interface probe failed: SessionAlreadyOpened"
    )))
}

@Test
func retryableConnectionErrorsStayBreadcrumbsUntilTheAutomaticRetryIsTerminal() {
    let retryable = KalamError.nativeOperationFailed(
        operation: "initialize",
        errorType: "ErrorDeviceSetup",
        message: "LIBUSB_ERROR_IO"
    )
    let deviceDetached = KalamError.nativeOperationFailed(
        operation: "initialize",
        errorType: "ErrorDeviceSetup",
        message: "LIBUSB_ERROR_NO_DEVICE"
    )
    let unsupported = KalamError.nativeOperationFailed(
        operation: "initialize",
        errorType: "ErrorDeviceInfo",
        message: "operation not supported"
    )

    #expect(shouldDeferMTPConnectionFailureReport(retryable, retryPending: true))
    #expect(!shouldDeferMTPConnectionFailureReport(retryable, retryPending: false))
    #expect(!shouldDeferMTPConnectionFailureReport(deviceDetached, retryPending: true))
    #expect(!shouldDeferMTPConnectionFailureReport(unsupported, retryPending: true))
}

@Test
func deviceLockedDirectoryFailureIsRecoverableButOnlyTerminalFailuresCreateIssues() {
    let error = KalamError.nativeOperationFailed(
        operation: "make_directory",
        errorType: "ErrorDeviceLocked",
        message: "device is not open"
    )
    let unrelatedLock = KalamError.nativeOperationFailed(
        operation: "list_directory",
        errorType: "ErrorDeviceLocked",
        message: "device is not open"
    )
    let finalFailure = TransferDirectoryRecoveryFailure(
        underlying: error,
        outcome: .retryFailed
    )

    #expect(shouldRecoverMTPDirectoryCreation(error))
    #expect(!shouldRecoverMTPDirectoryCreation(unrelatedLock))
    #expect(!ErrorLogger.shouldCaptureMessage(.warning))
    #expect(ErrorLogger.shouldReport(finalFailure.underlying))
    #expect(shouldAutomaticallyReconnectMTP(finalFailure.underlying))
}

@Test
func transferBreadcrumbContextContainsNoPathsOrDeviceIdentifiers() {
    let context = TransferTelemetryContext.make(
        direction: .localToMTP,
        fileCount: 12,
        totalBytes: 4_096,
        retryCount: 1,
        recoveryOutcome: "recovered",
        phase: "directory_recovery",
        nativeErrorType: "ErrorDeviceLocked"
    )
    let rendered = context.keys.sorted().map { key in
        "\(key)=\(String(describing: context[key]!))"
    }.joined(separator: " ").lowercased()

    #expect(context["direction"] as? String == "local_to_mtp")
    #expect(context["recovery_result"] as? String == "recovered")
    #expect(!rendered.contains("/users/"))
    #expect(!rendered.contains("/storage/"))
    #expect(!rendered.contains("serial"))
    #expect(!rendered.contains("device_id"))
    #expect(!rendered.contains("vid"))
    #expect(!rendered.contains("pid"))

    let scanContext = TransferTelemetryContext.sourceScanStarted(direction: .mtpToLocal)
    let renderedScanContext = scanContext.keys.sorted().map { key in
        "\(key)=\(String(describing: scanContext[key]!))"
    }.joined(separator: " ").lowercased()
    #expect(scanContext["operation_phase"] as? String == "source_scan")
    #expect(scanContext["direction"] as? String == "mtp_to_local")
    #expect(!renderedScanContext.contains("/users/"))
    #expect(!renderedScanContext.contains("/storage/"))
    #expect(!renderedScanContext.contains("serial"))
    #expect(!renderedScanContext.contains("device_id"))
    #expect(!renderedScanContext.contains("vid"))
    #expect(!renderedScanContext.contains("pid"))
}

@Test
func verifiedDeviceDetachStaysBreadcrumbWhileUnexpectedTimeoutsReport() {
    let error = KalamError.nativeOperationFailed(
        operation: "transfer",
        errorType: "ErrorFileTransfer",
        message: "LIBUSB_ERROR_TIMEOUT"
    )

    #expect(!shouldReportMTPTransportFailure(error, connectionIsActive: false))
    #expect(shouldReportMTPTransportFailure(error, connectionIsActive: true))
}

@Test
func transferCancellationIsRecognizedAsExpectedCompletion() {
    let error = KalamError.nativeOperationFailed(
        operation: "transfer",
        errorType: "ErrorTransferCancelled",
        message: "transfer cancelled"
    )

    #expect(isMTPTransferCancellation(error))
    #expect(!shouldReportMTPTransportFailure(error, connectionIsActive: true))
}

@Test
func cancellationRecoveryFailuresAreReportedButDiskFullIsFiltered() {
    let recoveryFailure = KalamError.nativeOperationFailed(
        operation: "transfer",
        errorType: "ErrorFileTransfer",
        message: "MTP cancellation recovery failed: device status did not recover: LIBUSB_ERROR_TIMEOUT"
    )
    let diskFull = NSError(
        domain: NSCocoaErrorDomain,
        code: Int(NSFileWriteOutOfSpaceError),
        userInfo: [NSLocalizedDescriptionKey: "There isn't enough space."]
    )

    #expect(ErrorLogger.shouldReport(recoveryFailure))
    #expect(shouldReportMTPTransportFailure(recoveryFailure, connectionIsActive: true))
    #expect(!ErrorLogger.shouldReport(diskFull))
}

@Test
func deviceStorageFullStopsTheQueueWithoutReportingOrReconnecting() {
    let full = KalamError.nativeOperationFailed(
        operation: "transfer",
        errorType: "ErrorStorageFull",
        message: "an error occured while uploading files. StoreFull"
    )
    let invalidHandle = KalamError.nativeOperationFailed(
        operation: "transfer",
        errorType: "ErrorGeneral",
        message: "InvalidObjectHandle"
    )
    let wrappedFull = TransferDirectoryRecoveryFailure(underlying: full, outcome: .retryFailed)

    #expect(isTransferStorageFull(full))
    #expect(isTransferStorageFull(wrappedFull))
    #expect(shouldStopTransferQueue(afterDirectoryPreparationError: full))
    #expect(!isMTPTransportFailure(full))
    #expect(!shouldAutomaticallyReconnectMTP(full))
    #expect(!ErrorLogger.shouldReport(full))
    #expect(!isTransferStorageFull(invalidHandle))
    #expect(ErrorLogger.shouldReport(invalidHandle))
}

@Test
func transferCompletionRequiresValidJSONAndPreservesNativeErrors() {
    guard case .success = decodeMTPTransferCompletion(#"{"data":true}"#) else {
        Issue.record("Expected a valid transfer completion")
        return
    }
    guard case .failure(let nativeError) = decodeMTPTransferCompletion(#"{"error":"transaction ID mismatch"}"#) else {
        Issue.record("Expected the native transfer error")
        return
    }
    #expect(nativeError.localizedDescription.contains("transaction ID mismatch"))

    guard case .failure(let malformedError) = decodeMTPTransferCompletion("not-json") else {
        Issue.record("Expected malformed completion to fail")
        return
    }
    #expect(malformedError is KalamError)
}

@Test
func closedSessionsRequireReconnectionBeforeRetrying() {
    for kind in ["ErrorListDirectory", "ErrorStorageInfo", "ErrorFileObjectRead"] {
        let error = KalamError.nativeOperationFailed(operation: "list_directory", errorType: kind, message: "SessionNotOpen")
        #expect(shouldAutomaticallyReconnectMTP(error))
        #expect(!shouldRetryMTPDirectory(error))
    }
}

@Test
func nativeDirectoryErrorsPreserveTypeAndNeverRenderBlank() {
    let error = KalamError.nativeOperationFailed(
        operation: "list_directory",
        errorType: "ErrorListDirectory",
        message: ""
    )

    #expect(error.localizedDescription.contains("ErrorListDirectory"))
    #expect(!error.localizedDescription.hasSuffix(": "))
    #expect(shouldRetryMTPDirectory(error))
    #expect(ErrorLogger.shouldReport(error))
}

@Test
func transferCompletionRejectsMissingNativeData() {
    guard case .failure = decodeMTPTransferCompletion(#"{"error":"","errorType":"","data":null}"#) else {
        Issue.record("Expected an incomplete completion response to fail")
        return
    }
}

@Test
func systemAndUserErrorsAreFilteredFromSentry() {
    // Notification authorization denied (UNErrorDomain: 1)
    let notifError = NSError(domain: "UNErrorDomain", code: 1, userInfo: nil)
    #expect(!ErrorLogger.shouldReport(notifError))

    // Network drops / connection lost (NSURLErrorDomain: -1005, -1009, -1011)
    let netLost = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost, userInfo: nil)
    let notConnected = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: nil)
    let badResponse = NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse, userInfo: nil)
    #expect(!ErrorLogger.shouldReport(netLost))
    #expect(!ErrorLogger.shouldReport(notConnected))
    #expect(!ErrorLogger.shouldReport(badResponse))

    // File permissions / cancellations (NSCocoaErrorDomain: 513, 257, 3072)
    let writeNoPerm = CocoaError(.fileWriteNoPermission)
    let readNoPerm = CocoaError(.fileReadNoPermission)
    let userCancelled = CocoaError(.userCancelled)
    #expect(!ErrorLogger.shouldReport(writeNoPerm))
    #expect(!ErrorLogger.shouldReport(readNoPerm))
    #expect(!ErrorLogger.shouldReport(userCancelled))

    // Multiple device error
    let multiDevice = KalamError.nativeOperationFailed(
        operation: "initialize",
        errorType: "ErrorMultipleDevice",
        message: "mtp: more than 1 device: Phone A, Phone B"
    )
    #expect(!ErrorLogger.shouldReport(multiDevice))

    // Disconnection / LIBUSB_ERROR_NO_DEVICE during initialize
    let noDeviceError = KalamError.nativeOperationFailed(
        operation: "initialize",
        errorType: "ErrorDeviceSetup",
        message: "opening after reset: LIBUSB_ERROR_NO_DEVICE"
    )
    #expect(!ErrorLogger.shouldReport(noDeviceError))

    // Real unexpected error should still report
    let unexpectedError = NSError(domain: NSCocoaErrorDomain, code: CocoaError.coderValueNotFound.rawValue, userInfo: nil)
    #expect(ErrorLogger.shouldReport(unexpectedError))
}
