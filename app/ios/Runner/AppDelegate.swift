import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Download notifications (background_downloader) need the app to be the
    // notification center's delegate.
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TahorIncomingLinks") {
      IncomingLinksPlugin.register(with: registrar)
    }
  }
}

/// Hands the web links other apps open in this one to Dart, over the
/// `tahorbrowser/links` channel: `initialLink` answers with the link the app
/// was started with, and `link` is called for each one that arrives later.
///
/// It is registered for the scene callbacks (the app uses scenes, so the
/// system delivers links there) and for the application callbacks that older
/// delivery paths use. Both only pass on `http` and `https` addresses.
final class IncomingLinksPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private let channel: FlutterMethodChannel
  private var launchLink: String?

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "tahorbrowser/links",
      binaryMessenger: registrar.messenger()
    )
    let instance = IncomingLinksPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
    registrar.addApplicationDelegate(instance)
    registrar.addSceneDelegate(instance)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "initialLink":
      result(launchLink)
      launchLink = nil
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The address as text when it is a web link, otherwise nil.
  private func webLink(_ url: URL?) -> String? {
    guard let url = url, let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    else { return nil }
    return url.absoluteString
  }

  private func send(_ link: String) {
    channel.invokeMethod("link", arguments: link)
  }

  // MARK: Scene callbacks

  /// The app was started by a link: held until Dart asks for it.
  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let options = connectionOptions else { return false }
    if let link = options.urlContexts.compactMap({ webLink($0.url) }).first {
      launchLink = link
      return true
    }
    if let link = options.userActivities.compactMap({ activityLink($0) }).first {
      launchLink = link
      return true
    }
    return false
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    guard let link = URLContexts.compactMap({ webLink($0.url) }).first else { return false }
    send(link)
    return true
  }

  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) -> Bool {
    guard let link = activityLink(userActivity) else { return false }
    send(link)
    return true
  }

  // MARK: Application callbacks

  func application(
    _ application: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    guard let link = webLink(url) else { return false }
    send(link)
    return true
  }

  func application(
    _ application: UIApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([Any]) -> Void
  ) -> Bool {
    guard let link = activityLink(userActivity) else { return false }
    send(link)
    return true
  }

  private func activityLink(_ activity: NSUserActivity) -> String? {
    guard activity.activityType == NSUserActivityTypeBrowsingWeb else { return nil }
    return webLink(activity.webpageURL)
  }
}
