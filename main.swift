import Carbon
import SwiftUI
import Vision

if CommandLine.arguments.contains("--test") {
  MainActor.assumeIsolated {
    let model = Model()
    model.receive("早上好，今天的天气怎么样？")
    precondition(model.job?.to == "en")
    model.input = "How are you today?"
    precondition(model.job == nil)
    model.run()
    precondition(model.job?.to == "zh-Hans")
    model.source = "ja"
    model.target = "ja"
    model.run()
    precondition(model.job == nil && !model.message.isEmpty)
    model.source = "en"
    model.run()
    precondition(model.job?.to == "ja")
    model.receive(nil)
    precondition(model.job == nil)
  }
  for claude in [true, false] {
    let api = Endpoint(
      url: "https://example.org/test", model: "test", claude: claude, key: "private-test-key")
    let body = try! api.request(prompt: "prompt", text: "", image: Data([1, 2, 3])).httpBody!
    precondition(String(decoding: body, as: UTF8.self).contains("AQID"))
    let encoded = try! JSONEncoder().encode(api)
    precondition(!String(decoding: encoded, as: UTF8.self).contains("private-test-key"))
    let response =
      claude ? #"{"content":[{"text":"ok"}]}"# : #"{"choices":[{"message":{"content":"ok"}}]}"#
    let parsed = try! api.parse(Data(response.utf8))
    precondition(parsed == "ok")
  }
  precondition(Endpoint(url: "http://example.org").destination == nil)
  print("Checks passed")
  exit(0)
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
  let model = Model()
  var window: NSWindow!
  var status: NSStatusItem!
  func applicationDidFinishLaunching(_ notification: Notification) {
    let edit = NSMenu()
    for (title, key, action) in [
      ("撤销", "z", "undo:"), ("剪切", "x", "cut:"), ("复制", "c", "copy:"), ("粘贴", "v", "paste:"),
      ("全选", "a", "selectAll:"),
    ] {
      edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
    }
    let main = NSMenu()
    let file = NSMenu()
    file.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    file.addItem(
      withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file
    main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
    NSApp.mainMenu = main
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 510, height: 540),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.title = "PockTran"
    window.contentView = NSHostingView(rootView: Panel(m: model, app: self))
    window.center()
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(
      systemSymbolName: "character.bubble", accessibilityDescription: "PockTran")
    status.button?.toolTip = "PockTran · 口袋翻译"
    let menu = NSMenu()
    for (title, action) in [
      ("输入翻译     ⌥I", #selector(show)), ("粘贴翻译", #selector(pasteText)),
      ("截图翻译     ⌥R", #selector(capture)), ("提取文字     ⌥O", #selector(ocr)),
      ("公式 LaTeX     ⌥F", #selector(math)), ("模型与隐私", #selector(configure)),
      ("关于 PockTran", #selector(about)),
      ("退出 PockTran", #selector(quit)),
    ] {
      menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }
    status.menu = menu
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var key = EventHotKeyID()
        GetEventParameter(
          event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &key)
        let id = key.id
        Task { @MainActor in
          guard !delegate.model.settings else {
            delegate.show()
            return
          }
          if id == 1 {
            delegate.show()
          } else if id == 2 {
            delegate.selection()
          } else if id == 3 {
            delegate.capture()
          } else if id == 4 {
            delegate.ocr()
          } else {
            delegate.math()
          }
        }
        return noErr
      }, 1, &spec, nil, nil)
    for (i, key) in [kVK_ANSI_I, kVK_ANSI_T, kVK_ANSI_R, kVK_ANSI_O, kVK_ANSI_F].enumerated() {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        UInt32(key), UInt32(optionKey), EventHotKeyID(signature: 0x595A_5945, id: UInt32(i + 1)),
        GetApplicationEventTarget(), 0, &ref) != noErr
      {
        model.warning += "⌥" + ["I", "T", "R", "O", "F"][i] + " 注册失败 "
      }
    }
    show()
  }
  @objc func about() {
    NSApp.activate(ignoringOtherApps: true)
    NSApp.orderFrontStandardAboutPanel(options: [
      .applicationName: "PockTran",
      .credits: NSAttributedString(string: "口袋翻译"),
    ])
  }
  @objc func show() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func pasteText() {
    show()
    model.receive(NSPasteboard.general.string(forType: .string))
  }
  func selection() {
    guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else {
      show()
      model.reset()
      model.message = "请在系统设置 → 隐私与安全性 → 辅助功能中允许 PockTran，再重新划词。"
      return
    }
    var element: CFTypeRef?
    var value: CFTypeRef?
    if AXUIElementCopyAttributeValue(
      AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &element)
      == .success, let element
    {
      AXUIElementCopyAttributeValue(
        element as! AXUIElement, kAXSelectedTextAttribute as CFString, &value)
    }
    show()
    model.receive(value as? String)
  }
  var capturing = false
  @objc func configure() {
    show()
    model.settings = true
  }
  enum Mode { case translate, text, formula }
  @objc func capture() { startCapture(.translate) }
  @objc func ocr() { startCapture(.text) }
  @objc func math() { startCapture(.formula) }
  func startCapture(_ mode: Mode) {
    guard !model.settings else {
      show()
      return
    }
    let endpoint = model.separate ? model.vision : model.api
    if mode == .formula && (endpoint.destination == nil || endpoint.model.isEmpty) {
      configure()
      return
    }
    guard !capturing else { return }
    capturing = true
    window.orderOut(nil)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".png")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-i", "-s", "-x", "-t", "png", url.path]
    process.terminationHandler = { task in
      defer { try? FileManager.default.removeItem(at: url) }
      var result: String?
      let png = task.terminationStatus == 0 && mode == .formula ? try? Data(contentsOf: url) : nil
      if task.terminationStatus == 0 && mode != .formula {
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US", "ja-JP", "zh-Hant", "ko-KR"]
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(url: url).perform([request])
        result = request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(
          separator: "\n")
      }
      let text = result
      Task { @MainActor in
        self.capturing = false
        self.show()
        if let png {
          self.model.input = ""
          self.model.query(endpoint, image: png)
        } else if let text, !text.isEmpty {
          if mode == .text {
            self.model.input = text
            self.model.extracted = true
            self.model.output = text
          } else {
            self.model.receive(text)
          }
        } else if task.terminationStatus == 0 {
          self.model.reset()
          self.model.message = "未能识别文字，请重新框选更清晰的区域。"
        } else if !CGPreflightScreenCaptureAccess() {
          self.model.reset()
          self.model.message = "请在系统设置 → 隐私与安全性中允许屏幕录制，再重试截图。"
        }
      }
    }
    do { try process.run() } catch {
      capturing = false
      show()
      model.reset()
      model.message = error.localizedDescription
    }
  }
}
let delegate = MainActor.assumeIsolated { Delegate() }
let application = NSApplication.shared
application.delegate = delegate
application.run()
