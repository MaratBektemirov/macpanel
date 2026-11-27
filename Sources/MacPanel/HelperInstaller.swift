import Foundation
import PanelProtocol

enum HelperInstaller {
    static func install(helperPath: String) -> String? {
        let scriptPath = NSTemporaryDirectory() + "macpanel-install-\(getpid()).sh"
        let script = """
        #!/bin/bash
        set -euo pipefail
        SRC=\(shellQuote(helperPath))
        install -d -m 755 -o root -g wheel /Library/PrivilegedHelperTools
        install -d -m 755 -o root -g wheel /Library/Logs/MacPanel
        install -m 755 -o root -g wheel "$SRC" /Library/PrivilegedHelperTools/com.macpanel.fanhelper
        cat > /Library/LaunchDaemons/com.macpanel.fanhelper.plist << 'PLIST'
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>Label</key>
        \t<string>com.macpanel.fanhelper</string>
        \t<key>Program</key>
        \t<string>/Library/PrivilegedHelperTools/com.macpanel.fanhelper</string>
        \t<key>RunAtLoad</key>
        \t<true/>
        \t<key>KeepAlive</key>
        \t<true/>
        \t<key>StandardOutPath</key>
        \t<string>/Library/Logs/MacPanel/helper.log</string>
        \t<key>StandardErrorPath</key>
        \t<string>/Library/Logs/MacPanel/helper.log</string>
        </dict>
        </plist>
        PLIST
        chown root:wheel /Library/LaunchDaemons/com.macpanel.fanhelper.plist
        chmod 644 /Library/LaunchDaemons/com.macpanel.fanhelper.plist
        launchctl bootout system/com.macpanel.fanhelper >/dev/null 2>&1 || true
        launchctl enable system/com.macpanel.fanhelper
        launchctl bootstrap system /Library/LaunchDaemons/com.macpanel.fanhelper.plist
        """
        do {
            try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)
        } catch {
            return "Could not prepare the installer"
        }
        defer { try? FileManager.default.removeItem(atPath: scriptPath) }

        let source = "do shell script \(appleQuote("/bin/bash \(scriptPath)")) with prompt \"MacPanel needs a helper to set the fan speed. This is asked once.\" with administrator privileges"
        var error: NSDictionary?
        let appleScript = NSAppleScript(source: source)
        appleScript?.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String
            if message?.isEmpty == false {
                return message
            }
            let number = error[NSAppleScript.errorNumber] as? Int
            if number == -128 { return "Installation cancelled" }
            return "Installation failed"
        }
        for _ in 0..<20 {
            if FileManager.default.fileExists(atPath: helperSocketPath) { return nil }
            usleep(100_000)
        }
        return "Helper installed, but the socket did not appear. See /Library/Logs/MacPanel/helper.log"
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleQuote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
