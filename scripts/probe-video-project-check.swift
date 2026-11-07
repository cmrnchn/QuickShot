// Native acceptance check; compiled with the production editor by probe-video-editor.sh.
// All writable paths are descendants of the private probe bundle's parent directory.
import Cocoa
import AVFoundation

private struct ProjectCheckFailure: Error, CustomStringConvertible {
    let description: String
}

@MainActor
func runVideoProjectCheck(input: URL, directory: URL) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw ProjectCheckFailure(description: message) }
        FileHandle.standardOutput.write(Data(("PASS " + message + "\n").utf8))
    }
    let fm = FileManager.default
    let root = directory.appendingPathComponent("project-check", isDirectory: true)
    let recordings = root.appendingPathComponent("Recordings", isDirectory: true)
    RecordingSessionStore.probeRoot = recordings
    let session = try RecordingSessionStore(filename: "Generated acceptance", root: recordings)
    try fm.copyItem(at: input, to: session.mediaURL)
    try session.update(status: "complete", error: nil)
    let original = try Data(contentsOf: session.mediaURL)
    let projectURL = session.directoryURL.appendingPathComponent("Generated acceptance.project.json")

    func open() async throws -> VideoEditorDocument {
        let snapshot = try VideoSourceSnapshot.prepare(url: session.mediaURL, deleteOnClose: true,
            workspaceRoot: root.appendingPathComponent("Working Sources"), recordingRoot: recordings)
        let prepared = try await PreparedVideoSource.load(snapshot)
        guard let asset = prepared.asset else { throw ProjectCheckFailure(description: "fixture requires video") }
        return VideoEditorDocument(prepared: prepared, asset: asset)
    }

    var document: VideoEditorDocument? = try await open()
    weak var releasedDocument = document
    let duration = document!.duration
    try check(duration > 1, "generated source metadata loaded")
    document!.edit(.all) { p in
        p.trimStart = duration * 0.05; p.trimEnd = duration * 0.95
        p.muted = true
        p.crop = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        p.look.frame.enabled = true; p.look.frame.padding = 0.12
        p.look.frame.aspect = .square
        p.look.cursor.appearance = .ring; p.look.cursor.size = 2
        p.zooms = [VideoZoomSegment(startTime: duration * 0.1, endTime: duration * 0.8, zoomLevel: 1.6)]
        p.censors = [VideoCensorSegment(startTime: duration * 0.1, endTime: duration * 0.2)]
        p.texts = [VideoTextSegment(startTime: duration * 0.2, endTime: duration * 0.6, text: "Editable saved project")]
        p.cuts = [VideoCutSegment(startTime: duration * 0.7, endTime: duration * 0.75)]
        p.speeds = [VideoSpeedSegment(startTime: duration * 0.3, endTime: duration * 0.4, speedFactor: 2)]
        p.freezes = [VideoFreezeSegment(atTime: duration * 0.5, holdDuration: 0.5)]
        p.captions = [VideoCaptionSegment(startTime: duration * 0.4, endTime: duration * 0.6, text: "Saved caption")]
    }
    let expected = document!.project.encoded()
    let expectedOutputDuration = VideoRenderPlanner.outputDuration(project: document!.project)
    try check(document!.isDirty && document!.canUndo, "edit is dirty and undoable before autosave")
    // Do not call saveNow: wait for the real debounced autosave and serial writer.
    for _ in 0..<100 {
        if !document!.isDirty && fm.fileExists(atPath: projectURL.path) { break }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    try check(!document!.isDirty, "debounced autosave completed and cleared dirty state")
    let saved = try Data(contentsOf: projectURL)
    try check(saved == expected, "autosave persisted every edited field and segment")
    document = nil
    try check(releasedDocument == nil, "first editor document released before reopen")
    document = try await open()
    try check(document!.project.encoded() == expected, "fresh source preparation reopened complete editable state")
    try check(abs(VideoRenderPlanner.outputDuration(project: document!.project) - expectedOutputDuration) < 0.0001,
              "reopened cuts, speed and freeze preserve output timing")
    try check(document!.source.mediaURL != session.mediaURL, "reopened document reads isolated source snapshot")
    let snapshotBytes = try Data(contentsOf: document!.source.mediaURL)
    try check(snapshotBytes == original, "reopened source snapshot preserves original media bytes")
    document!.edit([.segments, .render]) { $0.texts[0].text = "Edited after reopen" }
    try check(document!.canUndo && document!.project.texts[0].text == "Edited after reopen", "reopened text remains editable")
    document!.undo()
    try check(document!.project.encoded() == expected && document!.canRedo, "undo after reopen restores saved editable state")
    document!.redo()
    try check(document!.project.texts[0].text == "Edited after reopen", "redo after reopen restores fresh edit")

    // Exercise the same synchronous flush called by windowWillClose, with a
    // controlled filesystem obstruction to prove failed writes remain retryable.
    try fm.removeItem(at: projectURL)
    try fm.createDirectory(at: projectURL, withIntermediateDirectories: false)
    document!.saveNow(synchronously: true)
    try check(document!.isDirty, "failed project write retains dirty state")
    try fm.removeItem(at: projectURL)
    document!.saveNow(synchronously: true)
    try check(!document!.isDirty, "close-path synchronous flush retries failed write")
    let finalState = document!.project.encoded()
    document = nil
    document = try await open()
    try check(document!.project.encoded() == finalState, "second reopen retains post-reopen edits after close-path flush")
    document = nil
    session.removeIfEmpty()
    let finalOriginal = try Data(contentsOf: session.mediaURL)
    try check(finalOriginal == original, "closing disposable-source editors and empty-session cleanup retain durable original")
    FileHandle.standardOutput.write(Data(("PROJECT_ARTIFACTS " + root.path + "\n").utf8))
}
