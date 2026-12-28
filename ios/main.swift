import AVFoundation
import CoreBluetooth
import UIKit
import WebKit

// Gives the page the same Bluetooth scan call that Chrome has.
let bridge = """
{
  const bt = new EventTarget(), native = webkit.messageHandlers.native;
  bt.requestLEScan = async () => { await native.postMessage('scan'); return {active: true}; };
  Object.defineProperty(navigator, 'bluetooth', {value: bt});
  Object.defineProperty(navigator, 'vibrate', {value: () => { native.postMessage('buzz'); return true; }});
  window.nativeSignals = list => {
    for (const s of list) {
      const e = new Event('advertisementreceived');
      Object.assign(e, {device: {id: s.id}, name: s.name, rssi: s.rssi, manufacturerData: new Map(s.maker < 0 ? [] : [[s.maker, null]])});
      bt.dispatchEvent(e);
    }
  };
}
"""

final class FinderController: UIViewController, CBCentralManagerDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    private var web: WKWebView!
    private var central: CBCentralManager?
    private var waiting: ((Any?, String?) -> Void)?
    private var signals: [String: [String: Any]] = [:]
    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        // Playback lets beeps through when the silent switch is on.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        UIApplication.shared.isIdleTimerDisabled = true

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "native")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: safe.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
        ])
        let page = Bundle.main.url(forResource: "index", withExtension: "html")!
        web.loadFileURL(page, allowingReadAccessTo: page)

        // Devices can shout many times a second, so hand signals over in batches.
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.flush() }
    }

    private func flush() {
        guard !signals.isEmpty else { return }
        web.callAsyncJavaScript("nativeSignals(list)", arguments: ["list": Array(signals.values)], in: nil, in: .page)
        signals.removeAll()
    }

    private func heard(id: String, name: String?, rssi: Int, maker: Int) {
        signals[id] = ["id": id, "name": name ?? "", "rssi": rssi, "maker": maker]
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        if message.body as? String == "buzz" {
            haptic.impactOccurred()
            replyHandler(nil, nil)
            return
        }
        #if targetEnvironment(simulator)
        // The simulator has no Bluetooth, so send test signals down the same path.
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.heard(id: "aaaa1", name: "Test earbuds", rssi: -52, maker: -1)
            self?.heard(id: "bbbb2", name: nil, rssi: -88, maker: 0x4c)
        }
        replyHandler(nil, nil)
        #else
        waiting = replyHandler
        if let central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: .main) }
        #endif
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            answer(nil)
        case .poweredOff: answer("Bluetooth is off.")
        case .unauthorized: answer("Bluetooth is not allowed. Turn it on in Settings, Bluetooth finder.")
        case .unsupported: answer("This device has no Bluetooth.")
        default: break // still starting, another update follows
        }
    }

    private func answer(_ error: String?) {
        waiting?(nil, error)
        waiting = nil
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard RSSI.intValue < 0 else { return } // 127 means "could not measure"
        let bytes = [UInt8](advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data ?? Data())
        var maker = -1
        if bytes.count >= 2 { maker = Int(bytes[0]) + Int(bytes[1]) * 256 }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        heard(id: peripheral.identifier.uuidString, name: name, rssi: RSSI.intValue, maker: maker)
    }

    #if targetEnvironment(simulator)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("document.getElementById('start').click()")
    }
    #endif
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: scene)
        window?.rootViewController = FinderController()
        window?.makeKeyAndVisible()
    }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
