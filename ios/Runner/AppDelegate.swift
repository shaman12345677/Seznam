import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var accessedUrls: [String: URL] = [:]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "cz.zsmik.seznam/scoped_access",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "gone", message: nil, details: nil))
        return
      }
      switch call.method {
      case "bookmarkFromPath":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "bad_args", message: "path required", details: nil))
          return
        }
        result(self.bookmark(fromPath: path))
      case "resolveBookmark":
        guard let b64 = call.arguments as? String else {
          result(FlutterError(code: "bad_args", message: "bookmark required", details: nil))
          return
        }
        do {
          result(try self.resolveAndAccess(bookmarkBase64: b64))
        } catch {
          result(FlutterError(code: "resolve_failed", message: error.localizedDescription, details: nil))
        }
      case "stopAccess":
        if let path = call.arguments as? String {
          self.stopAccess(path: path)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func bookmark(fromPath path: String) -> String? {
    let url = URL(fileURLWithPath: path)
    let started = url.startAccessingSecurityScopedResource()
    defer {
      if started { url.stopAccessingSecurityScopedResource() }
    }
    do {
      let data = try url.bookmarkData(
        options: [.withSecurityScope],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      return data.base64EncodedString()
    } catch {
      // Path may already be inside sandbox (no scoped access needed).
      do {
        let data = try url.bookmarkData(
          options: [],
          includingResourceValuesForKeys: nil,
          relativeTo: nil
        )
        return data.base64EncodedString()
      } catch {
        return nil
      }
    }
  }

  private func resolveAndAccess(bookmarkBase64: String) throws -> String {
    guard let data = Data(base64Encoded: bookmarkBase64) else {
      throw NSError(
        domain: "Seznam",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Neplatný bookmark"]
      )
    }
    var stale = false
    let url = try URL(
      resolvingBookmarkData: data,
      options: [.withSecurityScope, .withoutUI],
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    )
    _ = url.startAccessingSecurityScopedResource()
    accessedUrls[url.path] = url
    return url.path
  }

  private func stopAccess(path: String) {
    if let url = accessedUrls.removeValue(forKey: path) {
      url.stopAccessingSecurityScopedResource()
    }
  }
}
