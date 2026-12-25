/*
See LICENSE folder for this sample's licensing information.

Abstract:
Manages export functionality for captured room data (Issue #14 refactoring).
*/

import UIKit
import RoomPlan
import ModelIO
import SceneKit

/// Handles room export operations and share sheet presentation
@MainActor
final class RoomExportManager {

    // MARK: - Properties

    private weak var presentingViewController: UIViewController?
    private weak var sourceView: UIView?

    // MARK: - Initialization

    init(presentingViewController: UIViewController, sourceView: UIView?) {
        self.presentingViewController = presentingViewController
        self.sourceView = sourceView
    }

    // MARK: - Export Methods

    /// Shows export options action sheet
    func showExportOptions(
        statistics: ScanStatistics,
        onFloorPlan: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onExportAll: @escaping () -> Void,
        onExport: @escaping (ExportFormat) -> Void
    ) {
        let alert = UIAlertController(
            title: AppConstants.Strings.exportTitle,
            message: "Detected: \(statistics.summary)\n\n\(AppConstants.Strings.exportMessage)",
            preferredStyle: .actionSheet
        )

        // Save Room option
        alert.addAction(UIAlertAction(title: L10n.Export.saveRoom.localized, style: .default) { _ in
            onSave()
        })

        // Scan-to-Plan: write every format from this one scan into one folder
        alert.addAction(UIAlertAction(title: "Export ALL formats (compare)", style: .default) { _ in
            onExportAll()
        })

        // View Floor Plan option
        alert.addAction(UIAlertAction(title: L10n.Export.viewFloorPlan.localized, style: .default) { _ in
            onFloorPlan()
        })

        for format in ExportFormat.allCases {
            alert.addAction(UIAlertAction(title: format.localizedName, style: .default) { _ in
                onExport(format)
            })
        }

        alert.addAction(UIAlertAction(title: AppConstants.Strings.cancelButton, style: .cancel))

        if let popover = alert.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView?.bounds ?? .zero
        }

        presentingViewController?.present(alert, animated: true)
    }

    /// Performs export of captured room to file
    func performExport(
        results: CapturedRoom,
        format: ExportFormat,
        onError: @escaping (RoomCaptureError) -> Void
    ) {
        let fileName = "\(AppConstants.Export.filePrefix)_\(formatDate(Date())).\(format.fileExtension)"
        let destinationURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        // Clean up any existing file
        try? FileManager.default.removeItem(at: destinationURL)

        do {
            if format.isIfcExport {
                // Generate IFC via Rust bimifc-writer from CapturedRoom data
                let floorPlanData = FloorPlanData.from(results)
                try IfcExportBridge.writeIFC(from: floorPlanData, to: destinationURL)
            } else if format.requiresConversion {
                // First export to USDZ, then convert
                let tempUSDZ = FileManager.default.temporaryDirectory.appendingPathComponent("temp_export.usdz")
                try? FileManager.default.removeItem(at: tempUSDZ)
                try results.export(to: tempUSDZ, exportOptions: format.exportOption)

                // Convert using ModelIO
                try convertToFormat(from: tempUSDZ, to: destinationURL, format: format)

                // Clean up temp file
                try? FileManager.default.removeItem(at: tempUSDZ)
            } else {
                try results.export(to: destinationURL, exportOptions: format.exportOption)
            }
            presentShareSheet(for: destinationURL, onError: onError)
        } catch {
            onError(RoomCaptureError.exportFailed(underlying: error))
        }
    }

    /// Scan-to-Plan: exports ONE scan in every format into ONE folder so the formats can be compared.
    /// Folder goes in Documents/ScanExports (visible in the Files app because UIFileSharingEnabled is on)
    /// and is also offered through the share sheet (AirDrop to the Mac).
    func performExportAll(
        results: CapturedRoom,
        keyframes: KeyframeRecorder? = nil,
        onError: @escaping (RoomCaptureError) -> Void
    ) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documents
            .appendingPathComponent("ScanExports", isDirectory: true)
            .appendingPathComponent("scan_\(formatDate(Date()))", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

            // 1. The three native USDZ variants
            for format in [ExportFormat.parametric, .mesh, .model] {
                let url = folderURL.appendingPathComponent("room_\(format.rawValue).usdz")
                try results.export(to: url, exportOptions: format.exportOption)
            }

            // 2. The raw CapturedRoom as JSON (the data the Scan-to-Plan app will draw from)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let jsonData = try encoder.encode(results)
            try jsonData.write(to: folderURL.appendingPathComponent("room.json"))

            // 3. Keyframe photos + camera poses + walk path (if the recorder captured any)
            if let keyframes, keyframes.keyframeCount > 0 {
                try keyframes.write(to: folderURL)
            }

            // 4. A small size report for the comparison table
            var report = "file, bytes\n"
            let files = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.fileSizeKey])
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                report += "\(file.lastPathComponent), \(size)\n"
            }
            report += "keyframe_photos, \(keyframes?.keyframeCount ?? 0)\npath_points, \(keyframes?.pathCount ?? 0)\n"
            try report.write(to: folderURL.appendingPathComponent("sizes.txt"), atomically: true, encoding: .utf8)

            presentShareSheet(for: folderURL, onError: onError)
        } catch {
            onError(RoomCaptureError.exportFailed(underlying: error))
        }
    }

    /// Convert USDZ to OBJ/STL using ModelIO
    private func convertToFormat(from sourceURL: URL, to destinationURL: URL, format: ExportFormat) throws {
        // Load USDZ with ModelIO
        let asset = MDLAsset(url: sourceURL)

        // Check if format is supported
        guard MDLAsset.canExportFileExtension(format.fileExtension) else {
            throw NSError(domain: "RoomExportManager", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Format \(format.fileExtension) not supported"])
        }

        // Export to target format
        try asset.export(to: destinationURL)
    }

    // MARK: - Private Methods

    private func presentShareSheet(for url: URL, onError: @escaping (RoomCaptureError) -> Void) {
        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activityVC.modalPresentationStyle = .popover

        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView?.bounds ?? .zero
        }

        activityVC.completionWithItemsHandler = { _, _, _, error in
            if let error = error {
                onError(RoomCaptureError.exportFailed(underlying: error))
            }
        }

        presentingViewController?.present(activityVC, animated: true)
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = AppConstants.Export.dateFormat
        return formatter.string(from: date)
    }
}
