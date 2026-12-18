// Gives a file its own icon: swift tools/set_icon.swift icon.icns file
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let icon = NSImage(contentsOfFile: args[1]),
      NSWorkspace.shared.setIcon(icon, forFile: args[2], options: []) else {
    print("Could not set the icon")
    exit(1)
}
