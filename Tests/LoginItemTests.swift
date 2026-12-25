import AppKit
import ServiceManagement
import Testing
@testable import MyNotch

/// 실제 로그인 항목 대신 응답하고, 받은 호출을 기록한다.
final class FakeLoginItems {
    var status = SMAppService.Status.notFound
    var statusAfterRegister = SMAppService.Status.enabled
    var error: Int?
    /// 사용자가 막아 둔 앱을 등록하면 오류를 내면서도 상태는 바뀔 수 있다.
    var changesStatusOnError = false
    var calls: [String] = []

    var service: LoginItemService {
        LoginItemService(
            status: { self.status },
            register: { try self.change("register", to: self.statusAfterRegister) },
            unregister: { try self.change("unregister", to: .notRegistered) })
    }

    private func change(_ call: String, to newStatus: SMAppService.Status) throws {
        calls.append(call)
        if error == nil || changesStatusOnError { status = newStatus }
        if let error { throw NSError(domain: "SMAppServiceErrorDomain", code: error) }
    }
}

struct LoginItemTests {
    let system = FakeLoginItems()
    let item: LoginItem

    init() { item = LoginItem(service: system.service) }

    @Test(arguments: [
        (SMAppService.Status.notRegistered, false, false),
        (.notFound, false, false),
        (.enabled, true, false),
        (.requiresApproval, true, true),
    ])
    func statusMapping(status: SMAppService.Status, isOn: Bool, needsApproval: Bool) {
        system.status = status
        item.refresh()
        #expect(item.isOn == isOn)
        #expect(item.needsApproval == needsApproval)
        #expect(system.calls.isEmpty, "상태를 읽기만 하고 스스로 등록하지 않음")
    }

    @Test func turningOnRegistersAndOffUnregisters() {
        item.isOn = true
        #expect(system.calls == ["register"])
        #expect(item.isOn)

        item.isOn = false
        #expect(system.calls == ["register", "unregister"])
        #expect(!item.isOn)
        #expect(item.errorCode == nil)
    }

    @Test func registeringMayStillNeedApproval() {
        system.statusAfterRegister = .requiresApproval
        item.isOn = true
        #expect(item.needsApproval)
        #expect(item.errorCode == nil)
    }

    @Test func errorIsHiddenWhenTheRequestTookEffect() {
        system.statusAfterRegister = .requiresApproval
        system.error = Int(kSMErrorLaunchDeniedByUser)
        system.changesStatusOnError = true
        item.isOn = true
        #expect(item.needsApproval)
        #expect(item.errorCode == nil)
    }

    @Test(arguments: [(SMAppService.Status.notFound, true), (.enabled, false)])
    func failureIsVisibleAndKeepsRealStatus(status: SMAppService.Status, turnOn: Bool) {
        system.status = status
        item.refresh()
        system.error = 1
        item.isOn = turnOn
        #expect(system.calls.count == 1)
        #expect(item.isOn == !turnOn)
        #expect(item.errorCode == 1)

        // 토글을 누르면 메뉴가 닫히므로, 다시 열었을 때도 오류가 남아 있어야 보인다.
        item.refresh()
        #expect(item.errorCode == 1)

        system.error = nil
        item.isOn = turnOn
        #expect(item.isOn == turnOn)
        #expect(item.errorCode == nil)
    }

    @Test func externalChangeIsPickedUpAndClearsOldError() {
        system.error = 1
        item.isOn = true
        #expect(item.errorCode == 1)

        // 메뉴를 열 때 AppKit이 보내는 알림으로 갱신되는지 확인한다.
        system.status = .enabled
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil)
        #expect(item.isOn)
        #expect(item.errorCode == nil)

        system.status = .requiresApproval
        item.refresh()
        #expect(item.needsApproval)
    }
}
