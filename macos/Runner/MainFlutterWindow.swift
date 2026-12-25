import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let windowCornerRadius: CGFloat = 10
  private var globalEventMonitor: Any?
  private var localEventMonitor: Any?
  private var hotkeyChannel: FlutterMethodChannel?

  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return true
  }

  override func awakeFromNib() {
    styleMask.remove(.titled)
    styleMask.insert(.resizable)
    styleMask.insert(.fullSizeContentView)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    titleVisibility = .hidden
    titlebarAppearsTransparent = true

    let flutterViewController = FlutterViewController()
    flutterViewController.view.wantsLayer = true
    flutterViewController.view.layer?.backgroundColor = NSColor.clear.cgColor
    flutterViewController.view.layer?.cornerRadius = windowCornerRadius
    flutterViewController.view.layer?.masksToBounds = true

    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.contentView?.wantsLayer = true
    self.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
    self.contentView?.layer?.cornerRadius = windowCornerRadius
    self.contentView?.layer?.masksToBounds = true
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "citrus_web/hotkey",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.hotkeyChannel = channel

    // Local monitor: foreground events. Always works, no permission needed.
    localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      self?.handleKeyEvent(event)
      return event
    }

    // Global monitor: background events. Non-consuming.
    if AXIsProcessTrusted() {
      globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
        self?.handleKeyEvent(event)
      }
    } else {
      let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
      AXIsProcessTrustedWithOptions(options)
    }

    // Notify Dart side of current state
    let ready = globalEventMonitor != nil
    DispatchQueue.main.async { [weak self] in
      self?.hotkeyChannel?.invokeMethod("hotkey_ready", arguments: ready)
    }

    super.awakeFromNib()
  }

  // MARK: - Shared key handler

  private func handleKeyEvent(_ event: NSEvent) {
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if modifiers == .command && event.keyCode == 37 {
      DispatchQueue.main.async { [weak self] in
        self?.hotkeyChannel?.invokeMethod("cmd_l_pressed", arguments: nil)
      }
    }
  }

  // MARK: - Cleanup

  deinit {
    if let monitor = globalEventMonitor {
      NSEvent.removeMonitor(monitor)
    }
    if let monitor = localEventMonitor {
      NSEvent.removeMonitor(monitor)
    }
  }
}
