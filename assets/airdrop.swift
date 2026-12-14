import AppKit
import Foundation

final class AirDropDelegate: NSObject, NSSharingServiceDelegate {
	private let app: NSApplication
	private var didFinish = false

	init(app: NSApplication) {
		self.app = app
	}

	private func finish() {
		guard !didFinish else { return }
		didFinish = true
		app.stop(nil)
	}

	func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
		finish()
	}

	func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
		finish()
	}
}

let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
guard !urls.isEmpty else { exit(1) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.activate(ignoringOtherApps: true)

let items: [Any] = urls
guard let service = NSSharingService(named: .sendViaAirDrop) else { exit(2) }
guard service.canPerform(withItems: items) else { exit(3) }

let delegate = AirDropDelegate(app: app)
service.delegate = delegate

let timeout = TimeInterval(ProcessInfo.processInfo.environment["HANDOFF_AIRDROP_TIMEOUT"] ?? "") ?? 300
_ = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { _ in
	app.stop(nil)
}

service.perform(withItems: items)
app.run()
