import UIKit

/// Simulator-validation launch hooks (inert without the args — Spec asked for
/// bit-selection screenshots, and driving the camera UI over ssh is not a
/// thing):
///   --kd-photo <asset|/abs/path>  auto-open the decode sheet with that photo
///   --kd-auto                     answer "Use card" for us (skip the editor)
///   --kd-tol <0...1>              initial key-zone tolerance (issue #5 slider)
///   --kd-drag                     scripted drags so bubbles show as FREE
///   --kd-holdkey                  don't auto-confirm the key (hold confirm stage)
enum KDDemo {
    static let photoArg: String? = value("--kd-photo")
    static let auto: Bool = has("--kd-auto")
    static let drag: Bool = has("--kd-drag")
    /// Hold on the key-confirm stage (slider + green overlay) for a shot.
    static let holdKey: Bool = has("--kd-holdkey")
    static let tolerance: Double? = value("--kd-tol").flatMap(Double.init)

    static var active: Bool { photoArg != nil }

    private static let args: [String] = CommandLine.arguments.dropFirst().filter { $0 != "--args" }
    private static func has(_ name: String) -> Bool { args.contains(name) }
    private static func value(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Bundle asset by default; an absolute path is a simulator-only
    /// convenience (the sim process sees the Mac filesystem).
    static func loadPhoto() -> UIImage? {
        guard let spec = photoArg else { return nil }
        if spec.hasPrefix("/"), FileManager.default.fileExists(atPath: spec) {
            return UIImage(contentsOfFile: spec)
        }
        let base = (spec as NSString).deletingPathExtension
        let ext = (spec as NSString).pathExtension
        if let path = Bundle.main.path(forResource: base, ofType: ext) {
            return UIImage(contentsOfFile: path)
        }
        return UIImage(named: base)
    }
}
