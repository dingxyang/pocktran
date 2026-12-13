import Carbon
import NaturalLanguage
import SwiftUI
import Translation
import Vision

let languages = ["zh-Hans", "en", "ja", "ko", "fr", "de", "es", "it", "pt", "ru", "zh-Hant"]
func name(_ code: String) -> String {
  Locale(identifier: "zh-Hans").localizedString(forIdentifier: code) ?? code
}
func detect(_ text: String) -> String {
  let lang = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "en"
  return lang == "zh" ? "zh-Hans" : lang
}
struct Job: Identifiable {
  let id = UUID()
  let text, from, to: String
}
@MainActor final class Model: ObservableObject {
  @Published var api =
    (try? JSONDecoder().decode(
      Endpoint.self, from: UserDefaults.standard.data(forKey: "api") ?? Data())) ?? Endpoint()
  {
    didSet { UserDefaults.standard.set(try? JSONEncoder().encode(api), forKey: "api") }
  }
  @Published var vision =
    (try? JSONDecoder().decode(
      Endpoint.self, from: UserDefaults.standard.data(forKey: "vision") ?? Data())) ?? Endpoint()
  {
    didSet { UserDefaults.standard.set(try? JSONEncoder().encode(vision), forKey: "vision") }
  }
  @Published var separate = UserDefaults.standard.bool(forKey: "separate") {
    didSet { UserDefaults.standard.set(separate, forKey: "separate") }
  }
  @Published var online = false
  @Published var settings = false
  @Published var preview: NSImage?
  @Published var formula = false
  @Published var extracted = false
  @Published var pending: Task<Void, Never>?
  @Published var input = "" { didSet { reset() } }
  @Published var source = "" { didSet { reset() } }
  @Published var target = "" { didSet { reset() } }
  @Published var output = ""
  @Published var message = ""
  @Published var job: Job?
  @Published var recent: [Job] = []
  @Published var copied = false
  @Published var pinned = false
  @Published var warning = ""
  var from: String { source.isEmpty ? detect(input) : source }
  var to: String { target.isEmpty ? (from.hasPrefix("zh") ? "en" : "zh-Hans") : target }
  func reset() {
    preview = nil
    pending?.cancel()
    pending = nil
    formula = false
    extracted = false
    copied = false
    job = nil
    output = ""
    message = ""
  }
  func run() {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    reset()
    guard from != to else {
      message = "原文与目标语言相同，请切换语言。"
      return
    }
    let item = Job(text: text, from: from, to: to)
    if online { query(api, translation: item) } else { job = item }
  }
  func receive(_ text: String?) {
    guard let text, !text.isEmpty else {
      reset()
      message = "没有读到文字，请复制后使用粘贴翻译。"
      return
    }
    input = text
    run()
  }
}
struct Worker: View {
  @ObservedObject var model: Model
  let job: Job
  var body: some View {
    ProgressView().controlSize(.small)
      .translationTask(
        source: Locale.Language(identifier: job.from), target: Locale.Language(identifier: job.to)
      ) { session in
        do {
          let result = try await session.translate(job.text)
          guard model.job?.id == job.id else { return }
          model.output = result.targetText
          model.recent = Array(([job] + model.recent.filter { $0.text != job.text }).prefix(15))
        } catch {
          guard model.job?.id == job.id else { return }
          model.message = "翻译未完成。请检查系统语言包或手动选择原文语言。\n" + error.localizedDescription
        }
        model.job = nil
      }
  }
}
struct Panel: View {
  @ObservedObject var m: Model
  let app: Delegate
  @FocusState var editing: Bool
  @Environment(\.colorScheme) var scheme
  var accent: Color { Color(white: scheme == .dark ? 0.95 : 0.09) }
  var busy: Bool { m.pending != nil || m.job != nil }
  var empty: Bool { m.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  var sheetColor: Color { Color(nsColor: .textBackgroundColor) }
  func language(_ selection: Binding<String>, _ title: String) -> some View {
    Menu {
      Picker(title, selection: selection) {
        Text(title).tag("")
        Divider()
        ForEach(languages, id: \.self) { Text(name($0)).tag($0) }
      }.pickerStyle(.inline)
    } label: {
      HStack(spacing: 8) {
        Text(selection.wrappedValue.isEmpty ? title : name(selection.wrappedValue)).fontWeight(
          .medium)
        Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).foregroundStyle(.primary).frame(
      maxWidth: .infinity)
  }
  func shortcut(_ title: String, _ icon: String, _ key: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: icon).foregroundStyle(accent)
        Text(title)
        Text(key).font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
    }.buttonStyle(.plain).help(title + " " + key)
  }
  var header: some View {
    HStack(spacing: 12) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
      Text("PockTran").font(.system(size: 15, weight: .semibold)).padding(.leading, -6)
      Spacer()
      Menu {
        if m.recent.isEmpty { Text("暂无记录") }
        ForEach(m.recent) { item in
          Button(String(item.text.prefix(32))) {
            m.source = item.from
            m.target = item.to
            m.receive(item.text)
          }
        }
        Divider()
        Button("清空记录") { m.recent = [] }.disabled(m.recent.isEmpty)
      } label: {
        Image(systemName: "clock.arrow.circlepath").frame(width: 24, height: 28)
      }
      .menuIndicator(.hidden).fixedSize().help("最近翻译").accessibilityLabel("最近翻译")
      Button {
        m.pinned.toggle()
        app.window.level = m.pinned ? .floating : .normal
      } label: {
        Image(systemName: m.pinned ? "pin.fill" : "pin").foregroundStyle(
          m.pinned ? accent : .secondary
        ).frame(width: 24, height: 28)
      }.help(m.pinned ? "取消置顶" : "窗口置顶").accessibilityLabel("窗口置顶")
      Button {
        m.settings = true
      } label: {
        Image(systemName: "gearshape").frame(width: 24, height: 28)
      }
      .keyboardShortcut(",").help("模型与隐私 ⌘,").accessibilityLabel("模型与隐私")
    }.buttonStyle(.plain).font(.system(size: 15))
  }
  var languagesBar: some View {
    HStack(spacing: 0) {
      language($m.source, "自动检测")
      Button {
        let a = m.from
        let b = m.to
        if !m.output.isEmpty && !m.extracted { m.input = m.output }
        m.source = b
        m.target = a
      } label: {
        Image(systemName: "arrow.left.arrow.right").foregroundStyle(accent).frame(
          width: 36, height: 30
        )
        .background(accent.opacity(0.09), in: Capsule())
      }.buttonStyle(.plain).help("交换语言").accessibilityLabel("交换语言")
      language($m.target, "中英互译")
    }.disabled(m.formula).padding(.vertical, 6)
  }
  var editor: some View {
    VStack(spacing: 12) {
      ZStack(alignment: .topLeading) {
        if let preview = m.preview {
          Image(nsImage: preview).resizable().scaledToFit().frame(
            maxWidth: .infinity, maxHeight: 160)
        } else {
          if empty && m.input.isEmpty {
            Text("输入文字，或按 ⌥T 翻译选中内容").foregroundStyle(.secondary).padding(.leading, 5)
              .allowsHitTesting(false)
          }
          TextEditor(text: $m.input).focused($editing).scrollContentBackground(.hidden)
            .accessibilityLabel("原文")
        }
      }.font(.system(size: 16)).frame(minHeight: 76).padding(.horizontal, -5)
      HStack(spacing: 12) {
        Button {
          m.receive(NSPasteboard.general.string(forType: .string))
        } label: {
          Label("粘贴翻译", systemImage: "doc.on.clipboard")
        }
        if !empty || m.formula || !m.message.isEmpty {
          Button {
            m.input = ""
            editing = true
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.help("清空").accessibilityLabel("清空")
        }
        Spacer()
        Text(m.formula ? "框选图片" : "\(m.input.count) 字符").font(.caption).monospacedDigit()
        Button {
          m.run()
        } label: {
          HStack(spacing: 10) {
            Text("翻译").fontWeight(.semibold)
            Text("⌘↩").font(.caption).opacity(0.85)
          }.frame(width: 94, height: 32).foregroundStyle(scheme == .dark ? Color.black : Color.white)
            .background(
              accent, in: RoundedRectangle(cornerRadius: 9)
            )
            .opacity(empty || busy ? 0.78 : 1)
        }.keyboardShortcut(.return, modifiers: .command).disabled(empty || busy)
      }.buttonStyle(.plain).foregroundStyle(.secondary)
    }.padding(16).frame(maxHeight: .infinity)
  }
  var result: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(
          systemName: m.formula ? "function" : m.extracted ? "text.viewfinder" : "character.bubble")
        Text(
          m.formula
            ? "LaTeX" : m.extracted ? "识别结果" : empty ? "译文" : name(m.from) + "  →  " + name(m.to)
        ).fontWeight(.semibold)
        Spacer()
        if busy {
          if let job = m.job {
            Worker(model: m, job: job).id(job.id)
          } else {
            ProgressView().controlSize(.small)
          }
          Button("取消") { m.reset() }
        } else {
          Button {
            NSPasteboard.general.clearContents()
            m.copied = NSPasteboard.general.setString(m.output, forType: .string)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { m.copied = false }
          } label: {
            Label(m.copied ? "已复制" : "复制", systemImage: m.copied ? "checkmark" : "doc.on.doc")
          }
          .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(m.output.isEmpty).help(
            "复制结果 ⇧⌘C")
        }
      }.buttonStyle(.plain).foregroundStyle(accent).frame(height: 24)
      ScrollView {
        VStack(alignment: .leading, spacing: 8) {
          if !m.message.isEmpty {
            Label(m.message, systemImage: "exclamationmark.triangle").textSelection(.enabled)
            if m.online || m.formula { Button("检查模型设置") { m.settings = true } }
          } else if m.output.isEmpty {
            Text(busy ? (m.formula ? "正在识别公式…" : "正在翻译…") : "译文会显示在这里").foregroundStyle(.secondary)
          } else {
            Text(m.output).font(.system(size: 17, design: m.formula ? .monospaced : .default))
              .lineSpacing(5).textSelection(.enabled)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(minHeight: 72)
    }.padding(16).frame(maxHeight: .infinity).background(
      accent.opacity(scheme == .dark ? 0.085 : 0.045))
  }
  var body: some View {
    VStack(spacing: 10) {
      header
      if !m.warning.isEmpty { Label(m.warning, systemImage: "exclamationmark.triangle").foregroundStyle(.primary) }
      VStack(spacing: 0) {
        languagesBar
        Divider()
        editor
        Divider()
        result
      }.background(sheetColor).clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.09)))
      HStack(spacing: 0) {
        shortcut("截图翻译", "viewfinder", "⌥R", action: app.capture)
        Divider().frame(height: 16)
        shortcut("提取文字", "text.viewfinder", "⌥O", action: app.ocr)
        Divider().frame(height: 16)
        shortcut("识别公式", "function", "⌥F", action: app.math)
      }.background(sheetColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
      HStack {
        Button {
          m.settings = true
        } label: {
          Label(
            m.online ? "API · " + m.api.model : "Apple 本机翻译",
            systemImage: m.online ? "network" : "laptopcomputer"
          ).lineLimit(1)
        }.buttonStyle(.plain).help("文字翻译引擎")
        Spacer()
        Text("⌥I 输入    ⌥T 划词").fixedSize()
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
    }.padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 4)
      .frame(minWidth: 430, minHeight: 480).background(
        Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
      ).tint(accent).onAppear { editing = true }
      .sheet(isPresented: $m.settings, onDismiss: { editing = true }) { SettingsPanel(m: m) }
  }
}
