import SwiftUI


public enum TransferState: Equatable {
    case idle
    case transferring
    case paused
    case cancelling
    case completed
    case failed(String)
    case cancelled

    public var isTerminal: Bool {
        switch self {
        case .completed, .cancelled, .failed: return true
        default: return false
        }
    }
}


public class TransferBatch: ObservableObject {
    @Published public var items: [TransferItem] = [] {
        didSet {
            if !isUpdatingItem {
                recalculateTotals()
            }
        }
    }
    @Published public var currentItemIndex: Int = 0
    @Published public var state: TransferState = .idle
    @Published public var startTime: Date? = nil
    @Published public var bytesPerSecond: Double = 0

    private var speedSamples: [(time: Date, bytes: Int64)] = []
    private let maxSpeedSamples = 10

    private var cachedCompletedCount: Int = 0
    private var cachedFailedCount: Int = 0
    private var cachedTotalBytes: Int64 = 0
    private var cachedTotalBytesTransferred: Int64 = 0
    private var isUpdatingItem = false
    private(set) var fullRecalculationCount = 0

    public var totalFileCount: Int { items.count }

    public var completedFileCount: Int { cachedCompletedCount }

    public var failedFileCount: Int { cachedFailedCount }

    public var totalBytes: Int64 { cachedTotalBytes }

    public var totalBytesTransferred: Int64 { cachedTotalBytesTransferred }

    public var overallProgress: Double {
        guard cachedTotalBytes > 0 else { return 0 }
        return max(0, min(Double(cachedTotalBytesTransferred) / Double(cachedTotalBytes), 1.0))
    }

    private func recalculateTotals() {
        fullRecalculationCount += 1
        var completed = 0
        var failed = 0
        var total: Int64 = 0
        var transferred: Int64 = 0

        for item in items {
            if item.status == .completed { completed += 1 }
            else if item.status == .failed { failed += 1 }
            total += item.fileSize
            transferred += item.bytesTransferred
        }

        cachedCompletedCount = completed
        cachedFailedCount = failed
        cachedTotalBytes = total
        cachedTotalBytesTransferred = transferred
    }

    /// Applies a single queue-item mutation and adjusts aggregate values in O(1).
    /// Assigning a new `items` array still performs a full rebuild.
    func updateItem(at index: Int, _ update: (inout TransferItem) -> Void) {
        guard items.indices.contains(index) else { return }

        let previous = items[index]
        var updated = previous
        update(&updated)

        cachedCompletedCount += (updated.status == .completed ? 1 : 0)
            - (previous.status == .completed ? 1 : 0)
        cachedFailedCount += (updated.status == .failed ? 1 : 0)
            - (previous.status == .failed ? 1 : 0)
        cachedTotalBytes += updated.fileSize - previous.fileSize
        cachedTotalBytesTransferred += updated.bytesTransferred - previous.bytesTransferred

        isUpdatingItem = true
        items[index] = updated
        isUpdatingItem = false
    }

    func failRemainingItems(_ message: String) {
        // Publish once, even when a disconnect leaves thousands of queued files.
        var updated = items
        for index in updated.indices where !updated[index].status.isTerminal {
            updated[index].markFailed(message)
        }
        items = updated
    }

    public var currentItem: TransferItem? {
        guard currentItemIndex >= 0 && currentItemIndex < items.count else { return nil }
        return items[currentItemIndex]
    }

    public var elapsedTime: TimeInterval {
        guard let start = startTime else { return 0 }
        return Date().timeIntervalSince(start)
    }

    public var estimatedTimeRemaining: TimeInterval? {
        guard bytesPerSecond > 0 else { return nil }
        let remainingBytes = Double(max(0, totalBytes - totalBytesTransferred))
        return remainingBytes / bytesPerSecond
    }

    public var isActive: Bool {
        state == .transferring
    }

    public var isCancelling: Bool {
        state == .cancelling
    }

    public var canPause: Bool {
        state == .transferring
    }

    public var canResume: Bool {
        state == .paused
    }


    public func start() {
        state = .transferring
        startTime = Date()
        speedSamples.removeAll()
    }

    public func pause() {
        state = .paused
    }

    public func resume() {
        state = .transferring
    }

    public func beginCancellation() {
        guard !state.isTerminal else { return }
        state = .cancelling
    }

    public func finishCancellation() {
        state = .cancelled
    }

    public func complete() {
        state = .completed
    }

    public func recordSpeedSample(bytesTransferredNow: Int64) {
        let now = Date()
        speedSamples.append((time: now, bytes: bytesTransferredNow))
        if speedSamples.count > maxSpeedSamples {
            speedSamples.removeFirst()
        }

        guard speedSamples.count >= 2 else { return }
        let oldest = speedSamples.first!
        let newest = speedSamples.last!
        let timeDelta = newest.time.timeIntervalSince(oldest.time)
        guard timeDelta > 0 else { return }
        let bytesDelta = Double(newest.bytes - oldest.bytes)
        bytesPerSecond = max(0, bytesDelta / timeDelta)
    }

    public func updateCurrentItemProgress(bytesTransferred: Int64) {
        guard items.indices.contains(currentItemIndex) else { return }
        updateItem(at: currentItemIndex) {
            $0.updateProgress(bytesTransferred: bytesTransferred)
        }
        recordSpeedSample(bytesTransferredNow: totalBytesTransferred)
    }

    public func advanceToNextItem() {
        guard items.indices.contains(currentItemIndex) else { return }
        updateItem(at: currentItemIndex) { $0.markCompleted() }
        if currentItemIndex < items.count - 1 {
            currentItemIndex += 1
        } else {
            complete()
        }
    }

    public func failCurrentItem(error: String) {
        guard items.indices.contains(currentItemIndex) else { return }
        updateItem(at: currentItemIndex) { $0.markFailed(error) }
        if currentItemIndex < items.count - 1 {
            currentItemIndex += 1
        } else {
            complete()
        }
    }
}


public struct TransferProgressView: View {
    @ObservedObject public var batch: TransferBatch

    public var onCancel: () -> Void = {}
    public var onPause: () -> Void = {}
    public var onResume: () -> Void = {}
    public var onDismiss: () -> Void = {}

    @State private var isPulsing: Bool = false

    @State private var isMinimized: Bool = false

    @State private var elapsedTimerTick: Int = 0
    private let elapsedTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    public var body: some View {
        VStack(spacing: 0) {
            Divider()

            if isMinimized {
                minimizedView
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 12) {
                    HStack(alignment: .center) {
                        transferStatusIcon

                        VStack(alignment: .leading, spacing: 2) {
                            Text(statusTitle)
                                .font(.headline)
                                .fontWeight(.semibold)

                            Text(statusSubtitle)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                    fileCountBadge

                    Button(action: { isMinimized = true }) {
                        Image(systemName: "chevron.down")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Minimize progress panel")
                    .padding(.leading, 4)
                }

                    overallProgressSection

                    if let currentFile = batch.currentItem, batch.isActive || batch.state == .paused || batch.isCancelling {
                        currentFileSection(currentFile)
                    }

                    statsRow

                    controlButtons
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color(NSColor.windowBackgroundColor).opacity(0.7)
            }
        )
        .onReceive(elapsedTimer) { _ in
            if batch.isActive {
                elapsedTimerTick += 1
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
    }


    private var minimizedView: some View {
        HStack(spacing: 10) {
            transferStatusIcon
                .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 1) {
                Text(statusTitle)
                    .font(.caption)
                    .fontWeight(.semibold)
                Text(statusSubtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .lineLimit(1)

            ProgressView(value: batch.overallProgress)
                .progressViewStyle(.linear)
                .frame(width: 120)

            Text(formatPercentage(batch.overallProgress))
                .font(.caption2)
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(width: 36)

            Spacer()

            Button(action: { isMinimized = false }) {
                Image(systemName: "chevron.up")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .help("Expand progress details")

            if batch.isActive || batch.state == .paused {
                Button(role: .destructive, action: {
                    onCancel()
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("Cancel transfer")
            }
        }
    }


    public init(
        batch: TransferBatch,
        onCancel: @escaping () -> Void = {},
        onPause: @escaping () -> Void = {},
        onResume: @escaping () -> Void = {},
        onDismiss: @escaping () -> Void = {}
    ) {
        self.batch = batch
        self.onCancel = onCancel
        self.onPause = onPause
        self.onResume = onResume
        self.onDismiss = onDismiss
    }


    private var transferStatusIcon: some View {
        Group {
            switch batch.state {
            case .transferring:
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                    .opacity(isPulsing ? 0.6 : 1.0)
                    .symbolEffect(.pulse, isActive: batch.isActive)
            case .paused:
                Image(systemName: "pause.circle.fill")
                    .font(.title2)
                    .foregroundColor(.yellow)
            case .cancelling:
                ProgressView()
                    .controlSize(.small)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(.green)
            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(.red)
            case .cancelled:
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(.secondary)
            case .idle:
                Image(systemName: "circle.dotted")
                    .font(.title2)
                    .foregroundColor(.secondary)
            }
        }
    }


    private var statusTitle: String {
        switch batch.state {
        case .transferring: return "Transferring Files…"
        case .paused: return "Transfer Paused"
        case .cancelling: return "Cancelling Transfer…"
        case .completed:
            if batch.failedFileCount > 0 {
                return "Transfer Completed with Errors"
            }
            return "Transfer Complete"
        case .failed(let msg): return "Transfer Failed: \(msg)"
        case .cancelled: return "Transfer Cancelled"
        case .idle: return "Ready"
        }
    }

    private var statusSubtitle: String {
        switch batch.state {
        case .transferring:
            if let current = batch.currentItem {
                return "Copying \(current.fileName)"
            }
            return "Preparing…"
        case .paused:
            if let current = batch.currentItem, current.status == .transferring {
                return "Pausing after \(current.fileName) completes..."
            }
            return "Tap Resume to continue"
        case .cancelling:
            return "Waiting for the MTP session to clean up…"
        case .completed:
            let duration = formatDuration(batch.elapsedTime)
            return "Completed in \(duration)"
        case .failed:
            return "\(batch.completedFileCount) of \(batch.totalFileCount) files transferred"
        case .cancelled:
            return "\(batch.completedFileCount) of \(batch.totalFileCount) files were transferred before cancellation"
        case .idle:
            return "No active transfers"
        }
    }


    private var fileCountBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "doc.on.doc")
                .font(.caption2)
            Text("\(batch.completedFileCount) of \(batch.totalFileCount) files")
                .font(.caption)
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            Capsule()
                .stroke(Color(NSColor.separatorColor), lineWidth: 0.5)
        )
    }


    private var overallProgressSection: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(NSColor.controlBackgroundColor))

                    RoundedRectangle(cornerRadius: 4)
                        .fill(overallProgressColor)
                        .frame(width: max(0, geometry.size.width * CGFloat(batch.overallProgress)))
                }
            }
            .frame(height: 8)

            HStack {
                Text(formatPercentage(batch.overallProgress))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundColor(.primary)

                Spacer()

                Text("\(formatBytes(batch.totalBytesTransferred)) of \(formatBytes(batch.totalBytes))")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var overallProgressColor: Color {
        switch batch.state {
        case .transferring: return .accentColor
        case .paused: return .yellow
        case .cancelling: return .orange
        case .completed: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        case .idle: return .secondary
        }
    }


    private func currentFileSection(_ item: TransferItem) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: fileIcon(for: item.fileName))
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.fileName)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(item.destinationPath)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                Spacer()

                Text("\(formatBytes(item.bytesTransferred)) / \(formatBytes(item.fileSize))")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(NSColor.controlBackgroundColor))

                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.accentColor.opacity(0.6))
                        .frame(width: max(0, geometry.size.width * CGFloat(item.progress)))
                }
            }
            .frame(height: 4)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.5))
        )
    }


    private var statsRow: some View {
        HStack(spacing: 16) {
            statItem(
                icon: "gauge.with.dots.needle.bottom.50percent",
                label: "Speed",
                value: batch.isActive && batch.bytesPerSecond > 0 ? formatSpeed(batch.bytesPerSecond) : "—"
            )

            Divider().frame(height: 16)

            statItem(
                icon: "clock",
                label: "Remaining",
                value: etaDisplayString
            )

            Divider().frame(height: 16)

            statItem(
                icon: "timer",
                label: "Elapsed",
                value: formatDuration(batch.elapsedTime)
            )

            if batch.failedFileCount > 0 {
                Divider().frame(height: 16)

                statItem(
                    icon: "exclamationmark.triangle.fill",
                    label: "Failed",
                    value: "\(batch.failedFileCount)",
                    valueColor: .red
                )
            }
        }
        .padding(.horizontal, 4)
    }

    private var etaDisplayString: String {
        guard batch.isActive else {
            if batch.state == .paused { return "Paused" }
            if batch.isCancelling { return "Cancelling" }
            if batch.state == .completed { return "Done" }
            return "—"
        }
        guard batch.bytesPerSecond > 0 else {
            return formatDuration(batch.elapsedTime)
        }
        guard let eta = batch.estimatedTimeRemaining else { return "—" }
        return "About \(formatDuration(eta))"
    }

    private func statItem(
        icon: String,
        label: String,
        value: String,
        valueColor: Color = .primary
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                Text(value)
                    .font(.caption)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundColor(valueColor)
            }
        }
    }


    private var controlButtons: some View {
        HStack(spacing: 12) {
            Spacer()

            if batch.canPause {
                Button(action: {
                    onPause()
                }) {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.subheadline)
                        .fontWeight(.medium)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            if batch.canResume {
                Button(action: {
                    onResume()
                }) {
                    Label("Resume", systemImage: "play.fill")
                        .font(.subheadline)
                        .fontWeight(.medium)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }

            if batch.isActive || batch.state == .paused {
                Button(role: .destructive, action: {
                    onCancel()
                }) {
                    Label("Cancel", systemImage: "xmark.circle.fill")
                        .font(.subheadline)
                        .fontWeight(.medium)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            if batch.state == .completed || batch.state == .cancelled {
                Button(action: onDismiss) {
                    Label("Dismiss", systemImage: "xmark")
                        .font(.subheadline)
                        .fontWeight(.medium)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
    }


    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func formatPercentage(_ fraction: Double) -> String {
        let pct = fraction * 100
        if pct >= 99.95 && fraction < 1.0 {
            return "99.9%"
        }
        if fraction >= 1.0 {
            return "100%"
        }
        return String(format: "%.1f%%", pct)
    }

    private func formatSpeed(_ bytesPerSec: Double) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return "\(formatter.string(fromByteCount: Int64(bytesPerSec)))/s"
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let totalSeconds = Int(seconds)
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        let minutes = totalSeconds / 60
        let secs = totalSeconds % 60
        if minutes < 60 {
            return "\(minutes)m \(secs)s"
        }
        let hours = minutes / 60
        let mins = minutes % 60
        return "\(hours)h \(mins)m"
    }

    private func fileIcon(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "heic", "webp":
            return "photo"
        case "mp4", "mov", "avi", "mkv":
            return "film"
        case "mp3", "aac", "flac", "wav", "m4a":
            return "music.note"
        case "pdf":
            return "doc.richtext"
        case "zip", "gz", "tar", "rar":
            return "doc.zipper"
        default:
            return "doc"
        }
    }
}


public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material, blendingMode: NSVisualEffectView.BlendingMode) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .followsWindowActiveState
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
