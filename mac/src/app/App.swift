import AppKit
import SystemConfiguration

@main
final class App: NSObject, NSApplicationDelegate {
    private var link: Link!
    private var menu: MenuController!
    private var capture: Capture!
    private var clipboard: Clipboard!
    private var monitors: Monitors!
    private var files: Files!

    static let logDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Ieum")
    static let dataDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Ieum")

    static func main() {
        Autostart.runCommand()
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: "local.ieum").contains(where: { $0.processIdentifier != me.processIdentifier }) {
            exit(0)                              // 이미 떠 있으면 새로 뜬 쪽이 물러난다
        }
        Log.start(dir: Self.logDir)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Log.write("시작", "이음 \(version) 맥")
        let identity: Identity
        do { identity = try Identity.loadOrCreate(at: Self.dataDir.appendingPathComponent("identity.key")) }
        catch {
            Log.write("시작 실패", "기기 열쇠를 읽지 못함(\(error))")
            let a = NSAlert(); a.messageText = "이음을 시작할 수 없어요"; a.informativeText = "기기 열쇠 파일을 읽지 못했습니다."
            a.runModal(); exit(1)
        }
        let name = SCDynamicStoreCopyLocalHostName(nil) as String? ?? "mac"
        link = Link(identity: identity, peers: PeerStore(file: Self.dataDir.appendingPathComponent("peer.json")), name: name)
        capture = Capture(link: link)
        monitors = Monitors(link: link)
        files = Files(link: link, capture: capture)
        menu = MenuController(link: link, capture: capture, monitors: monitors)
        link.onState = { [weak self, link, menu, capture, monitors, files] s in
            menu!.setState(s)
            var on = false
            if case .connected = s { on = true }
            capture!.setConnected(on); monitors!.setConnected(on); files!.setConnected(on)
            if on { link!.send(.canImage) } else { self?.clipboard?.imagesOK = false }
        }
        clipboard = Clipboard(send: { [link] in link!.send(.clipText($0)) }, sendPart: { [link] in link!.send($0) })
        link.onMsg = { [capture, clipboard, monitors] m in
            switch m {
            case .screenInfo(let w, let h): capture!.setScreen(width: w, height: h); monitors!.receive(width: w, height: h)
            case .displays(let d): capture!.setScale(d.scale); monitors!.receive(d)
            case .canPlace: monitors!.receivePlaces()
            case .clipText(let t): clipboard!.receive(t)
            case .canImage: clipboard!.imagesOK = true
            case .clipPart(let f, let d): clipboard!.receive(part: f, d)
            default: break
            }
        }
        capture.onRemote = { [menu, clipboard, monitors] on in
            menu!.setRemote(on); monitors!.setRemote(on)
            if on { clipboard!.sendIfChanged() }
        }
        capture.onScreen = { [monitors] in monitors!.setPointer($0) }
        capture.onBlocked = { [menu] in menu!.blocked($0) }
        capture.onReady = { [menu] in menu!.setPermission($0) }
        link.onPairCode = { [menu] in menu!.askCode($0, $1) }
        link.onPairEnded = { [menu] in menu!.closeCode() }
        capture.start()
        link.start()
    }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        files?.forget()
        // 그래도 맥의 종료 처리가 멈추면 앱이 꺼지지 않은 채 남는다. 3초 안에 꺼지지 않으면 입력을 돌려놓고 스스로 끝낸다
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [capture, link] in
            capture?.stop(); link?.stop()
            Log.write("종료", "꺼지지 않아 스스로 끝냄")
            _exit(0)
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ n: Notification) {
        capture?.stop()
        link?.stop()
        Log.write("종료")
    }
}
