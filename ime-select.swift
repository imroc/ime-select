import Cocoa
import Carbon

// ime-select — 通过 macOS TSM 端口请「键盘焦点所在的 App」自己切换输入源。
// 与在系统菜单栏点选输入法一致：旧输入法会收到正常的失活通知并完成组合输入收尾，
// 避免后台 TISSelectInputSource 在 macOS 26/27 上出现的「菜单栏已变、前台 App 打字仍是旧输入法」问题。
//
// 原理参考 laishulu/macism 4 的 TSMUtils.selectInFocusedApp（MIT License），
// 但去掉后台 --serve 守护进程与 TemporaryWindow 弹窗，对任意输入源（含 ABC 等键盘布局）统一走 TSM。

// 版本号由 Makefile 在编译前替换；直接用 swiftc 单文件编译时也可正常工作
private let imeSelectVersion = "1.0.0"

private let defaultTargetID = "com.apple.keylayout.ABC"
private let tsmTimeout: TimeInterval = 0.3
private let retryDelayUSec: useconds_t = 50000

private typealias KeyFocusFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<DarwinBoolean>) -> Int32
private typealias PSNToPIDFn = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>) -> OSStatus
private typealias RemotePortFn = @convention(c) (CFAllocator?, CFString, pid_t) -> Unmanaged<CFMessagePort>?
private typealias FlattenFn = @convention(c) (TISInputSource, UnsafeMutablePointer<Unmanaged<AnyObject>?>?) -> DarwinBoolean

private let rtldDefaultHandle = UnsafeMutableRawPointer(bitPattern: -2)!

private func cpsKeyFocusPID() -> pid_t? {
    guard let kfSym = dlsym(rtldDefaultHandle, "CPSGetKeyFocusProcess"),
          let p2pSym = dlsym(rtldDefaultHandle, "GetProcessPID") else { return nil }
    let kf = unsafeBitCast(kfSym, to: KeyFocusFn.self)
    let p2p = unsafeBitCast(p2pSym, to: PSNToPIDFn.self)
    var psn = ProcessSerialNumber()
    var ignored: DarwinBoolean = false
    var pid: pid_t = -1
    guard kf(&psn, &ignored) == 0, p2p(&psn, &pid) == noErr, pid > 0 else { return nil }
    return pid
}

private func keyFocusPID() -> pid_t? {
    // CPSGetKeyFocusProcess 依赖 WindowServer 连接；失败时再初始化 NSApplication 重试一次。
    if let pid = cpsKeyFocusPID() { return pid }
    _ = NSApplication.shared
    return cpsKeyFocusPID()
}

private func selectInFocusedApp(_ source: TISInputSource) -> Bool {
    guard let rpSym = dlsym(rtldDefaultHandle, "CFMessagePortCreatePerProcessRemote"),
          let flSym = dlsym(rtldDefaultHandle, "_CreateFlattenedInputSource"),
          let pid = keyFocusPID() else { return false }
    let remotePort = unsafeBitCast(rpSym, to: RemotePortFn.self)
    let flatten = unsafeBitCast(flSym, to: FlattenFn.self)

    var flatRef: Unmanaged<AnyObject>? = nil
    guard flatten(source, &flatRef).boolValue, let flat = flatRef?.takeRetainedValue() else { return false }
    let request = ["tsmInputSourceSelectedInpSrcKey": flat] as CFDictionary
    guard let data = CFPropertyListCreateData(nil, request, .xmlFormat_v1_0, 0, nil)?.takeRetainedValue(),
          let port = remotePort(nil, "com.apple.tsm.portname" as CFString, pid)?.takeRetainedValue() else { return false }

    // 同步请求：返回时前台 App 已完成切换与组合输入收尾。
    var reply: Unmanaged<CFData>? = nil
    let status = CFMessagePortSendRequest(port, 7, data, tsmTimeout, tsmTimeout, CFRunLoopMode.defaultMode.rawValue, &reply)
    guard status == kCFMessagePortSuccess else { return false }
    if let replyData = reply?.takeRetainedValue(),
       let dict = CFPropertyListCreateWithData(nil, replyData, 0, nil, nil)?.takeRetainedValue() as? [String: Any],
       let error = dict["tsmInputModeReplyToServerErrorKey"] as? Int, error != 0 {
        return false
    }
    return true
}

private func currentInputSourceID() -> String {
    guard let cur = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let p = TISGetInputSourceProperty(cur, kTISPropertyInputSourceID) else { return "" }
    return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue() as? String ?? ""
}

private func inputSource(forID id: String) -> TISInputSource? {
    if let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
       let p = TISGetInputSourceProperty(ascii, kTISPropertyInputSourceID),
       (Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue() as? String) == id {
        return ascii
    }
    let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
    if let arr = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
       let first = arr.first {
        return first
    }
    let all = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    return all.first { s in
        guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return false }
        return (Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue() as? String) == id
    }
}

private func listEnabledInputSources() {
    let filter = [kTISPropertyInputSourceIsEnabled as String: true] as CFDictionary
    let list = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]) ?? []
    let curID = currentInputSourceID()
    for src in list {
        guard let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { continue }
        let id = Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue() as? String ?? ""
        var name = ""
        if let np = TISGetInputSourceProperty(src, kTISPropertyLocalizedName) {
            name = Unmanaged<AnyObject>.fromOpaque(np).takeUnretainedValue() as? String ?? ""
        }
        let marker = (id == curID) ? "*" : " "
        if name.isEmpty {
            print("\(marker) \(id)")
        } else {
            print("\(marker) \(id)  (\(name))")
        }
    }
}

private func printUsage() {
    print("""
    ime-select \(imeSelectVersion) — 通过 TSM 请焦点 App 切换 macOS 输入法的命令行工具

    用法:
      ime-select [选项] [输入源 ID]

    参数:
      输入源 ID             要切换到的 Input Source ID（例如 com.apple.keylayout.ABC、
                            com.tencent.inputmethod.wetype.pinyin）。不传时默认切到 ABC。

    选项:
      --list                列出本机已启用的输入源 ID（* 表示当前源），只读不切换
      --check               打印版本号与当前输入源 ID（格式：ime-select <ver> current=<id>），不切换
      -V, --version         只打印版本号
      -h, --help            显示本帮助

    输出与退出码:
      already-target        当前已是目标输入源（直接退出，未发送切换请求），退出码 0
      tsm <ms>ms            已通过 TSM 成功切换，退出码 0
      tis-fallback <ms>ms   TSM 两次超时/失败后回退到 TISSelectInputSource，退出码 0（最后兜底手段）
      找不到输入源 / 参数错误  stderr 输出原因，退出码 2

    示例:
      ime-select --list
      ime-select
      ime-select com.tencent.inputmethod.wetype.pinyin
      ime-select --check
    """)
}

private func writeError(_ msg: String) {
    FileHandle.standardError.write("ime-select: \(msg)\n".data(using: .utf8)!)
}

let args = Array(CommandLine.arguments.dropFirst())
var targetArg: String? = nil

for arg in args {
    switch arg {
    case "-h", "--help":
        printUsage()
        exit(0)
    case "--check":
        print("ime-select \(imeSelectVersion) current=\(currentInputSourceID())")
        exit(0)
    case "-V", "--version":
        print("ime-select \(imeSelectVersion)")
        exit(0)
    case "--list":
        listEnabledInputSources()
        exit(0)
    default:
        if arg.hasPrefix("-") {
            writeError("unknown option: \(arg)（用 --help 查看帮助）")
            exit(2)
        }
        if targetArg != nil {
            writeError("只能指定一个输入源 ID，多余参数: \(arg)")
            exit(2)
        }
        targetArg = arg
    }
}

let targetID = targetArg ?? defaultTargetID
let t0 = CFAbsoluteTimeGetCurrent()

if currentInputSourceID() == targetID {
    print("already-target")
    exit(0)
}

guard let target = inputSource(forID: targetID) else {
    writeError("input source not found: \(targetID)（可先用 ime-select --list 查看已启用的输入源 ID）")
    exit(2)
}

var ok = selectInFocusedApp(target)
if !ok {
    usleep(retryDelayUSec)
    ok = selectInFocusedApp(target)
}
if !ok {
    TISSelectInputSource(target)
}
let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
print("\(ok ? "tsm" : "tis-fallback") \(String(format: "%.1f", ms))ms")
