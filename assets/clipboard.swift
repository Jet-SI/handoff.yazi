import AppKit
import Foundation
let pb = NSPasteboard.general
pb.clearContents()
let fm = FileManager.default
let urls = CommandLine.arguments.dropFirst().map { path -> NSURL in
	var isDir = ObjCBool(false)
	_ = fm.fileExists(atPath: path, isDirectory: &isDir)
	return URL(fileURLWithPath: path, isDirectory: isDir.boolValue) as NSURL
}
let paths = Array(CommandLine.arguments.dropFirst())
let fileNamesType = NSPasteboard.PasteboardType(rawValue: "NSFilenamesPboardType")

var ok = pb.writeObjects(Array(urls))
ok = pb.setPropertyList(paths, forType: fileNamesType) || ok

if paths.count == 1, let first = urls.first as URL? {
	ok = pb.setString(first.absoluteString, forType: .fileURL) || ok
}

if !ok { exit(1) }
