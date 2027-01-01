#if SNAPSHOT_HARNESS
  import AppKit
  import NtfyAppLogic
  import NtfyCore
  import SwiftUI

  /// The entry point of the snapshot build: `NtfyMac --ui-snapshot <outdir>` draws every image of
  /// `SnapshotPlan` in both appearances and exits 0, or non-zero when one could not be drawn. With
  /// `SNAP_SHARD=n/count` it draws that share only, and `--ui-snapshot-clean <outdir>` removes the
  /// earlier images once for all shares (`scripts/snapshots.sh`). Without a flag it starts the app
  /// as usual.
  @main
  enum SnapshotEntry {
    static func main() {
      let arguments = CommandLine.arguments
      let clean = arguments.firstIndex(of: "--ui-snapshot-clean")
      guard let flag = clean ?? arguments.firstIndex(of: "--ui-snapshot") else {
        NtfyMacApp.main()
        return
      }
      let next = arguments.index(after: flag)
      let output = URL(
        fileURLWithPath: next < arguments.endIndex ? arguments[next] : ".build/snapshots",
        isDirectory: true)
      // A share's log goes to a file: what was drawn must be in it even when the process dies.
      setlinebuf(stdout)
      if clean != nil {
        do {
          try SnapshotRunner(output: output).clean()
          exit(0)
        } catch {
          print("cannot prepare the output directory: \(error)")
          exit(1)
        }
      }
      MainActor.assumeIsolated {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in
          let failures = await SnapshotRunner(output: output).run()
          exit(failures == 0 ? 0 : 1)
        }
        application.run()
      }
    }
  }

  @MainActor
  struct SnapshotRunner {
    let output: URL

    /// Draws only the entries whose id contains this (`SNAP_ONLY`), for iterating on one surface.
    private static var only: String { ProcessInfo.processInfo.environment["SNAP_ONLY"] ?? "" }

    /// `SNAP_SET=release`: only the pictures a release carries, under their fixed names.
    private static var isReleaseSet: Bool {
      ProcessInfo.processInfo.environment["SNAP_SET"] == "release"
    }

    /// What one run draws: the whole plan, or the release's pictures.
    private static var entries: [(spec: SnapshotSpec, shot: ReleaseShot?)] {
      let all: [(spec: SnapshotSpec, shot: ReleaseShot?)] =
        isReleaseSet
        ? SnapshotPlan.releaseShots.map { ($0.spec, $0) }
        : SnapshotPlan.specs.map { ($0, nil) }
      return all.filter { only.isEmpty || $0.spec.id.contains(only) }
    }

    /// The share of the plan this process draws (`SNAP_SHARD`); empty for all of it.
    private static var shard: String { ProcessInfo.processInfo.environment["SNAP_SHARD"] ?? "" }

    /// Creates the output folder and removes the earlier images. The folder may hold other files
    /// (SNAP_DIR=docs/images): only images go, and a `SNAP_ONLY` run keeps those too. A release run
    /// removes nothing.
    nonisolated func clean() throws {
      let fileManager = FileManager.default
      try fileManager.createDirectory(at: output, withIntermediateDirectories: true)
      guard (ProcessInfo.processInfo.environment["SNAP_ONLY"] ?? "").isEmpty,
        ProcessInfo.processInfo.environment["SNAP_SET"] != "release"
      else { return }
      for name in try fileManager.contentsOfDirectory(atPath: output.path)
      where SnapshotSpec.isImageName(name) {
        try fileManager.removeItem(at: output.appending(path: name))
      }
    }

    /// Draws everything; returns how many images failed.
    func run() async -> Int {
      let fileManager = FileManager.default
      let root = fileManager.temporaryDirectory.appending(
        path: "ntfy-mac-snapshots-\(UUID().uuidString)", directoryHint: .isDirectory)
      var entries = Self.entries
      if !Self.shard.isEmpty {
        guard let shard = SnapshotShard(Self.shard) else {
          print("SNAP_SHARD must be n/count, not \(Self.shard)")
          return 1
        }
        entries = shard.share(of: entries)
      }
      do {
        if Self.shard.isEmpty { try clean() }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
      } catch {
        print("cannot prepare the output directory: \(error)")
        return 1
      }
      defer { try? fileManager.removeItem(at: root) }
      var failures = 0
      var written = 0
      for entry in entries {
        do {
          written += try await draw(entry.spec, shot: entry.shot, root: root)
        } catch {
          print("FAILED \(entry.spec.id): \(error)")
          failures += 1
        }
      }
      print("wrote \(written) images to \(output.path)")
      return failures
    }

    /// One world and one window per appearance: a window that switches appearance keeps parts of
    /// its AppKit-backed views (the sidebar) in the old one.
    private func draw(_ spec: SnapshotSpec, shot: ReleaseShot?, root: URL) async throws -> Int {
      var written = 0
      for appearance in SnapshotAppearance.allCases {
        let world = try await SnapshotWorld(SnapshotWorldOptions(for: spec.target), root: root)
        var renderer = SnapshotRenderer(
          content: SnapshotViews.content(for: spec.target, world: world), width: spec.width,
          height: spec.height, isPopover: spec.target.window == nil, appearance: appearance)
        await renderer.settle()
        SnapshotViews.startFromAll(spec.target, world: world)
        // A release's History has nothing selected, unlike the reviewed state of the same name.
        if shot == nil || spec.target.window != .history {
          await SnapshotViews.prepare(spec.target, world: world)
        }
        await renderer.settle(700)
        if spec.height == nil { renderer.refit() }
        renderer.revealSelection()
        await renderer.settle(100)
        defer { renderer.close() }
        guard let image = renderer.png() else {
          await world.stop()
          throw SnapshotError.noImage
        }
        let name =
          shot?.fileName(appearance)
          ?? spec.fileName(appearance, renderedHeight: image.height)
        try image.data.write(to: output.appending(path: name))
        print(name)
        written += 1
        await world.stop()
      }
      return written
    }
  }

  enum SnapshotError: Error { case noImage }
#endif
