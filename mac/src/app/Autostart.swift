import ServiceManagement

/// 로그인할 때 자동 실행(맥의 로그인 항목). 시스템 설정 > 일반 > 로그인 항목에도 같이 보인다.
enum Autostart {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    /// 확인용: Ieum --autostart on|off|status. 창을 띄우지 않고 결과만 적고 끝난다.
    static func runCommand() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--autostart"), a.count > i + 1 else { return }
        do {
            if a[i + 1] == "on" { try set(true) } else if a[i + 1] == "off" { try set(false) }
            print("autostart \(isOn ? "on" : "off") (status \(SMAppService.mainApp.status.rawValue))")
            exit(0)
        } catch { print("autostart failed: \(error)"); exit(1) }
    }
}
