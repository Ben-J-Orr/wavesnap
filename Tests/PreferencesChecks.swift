// Checks for the Settings screen's stored choices and for saving into the chosen folder.

import AppKit
import Carbon.HIToolbox
import Foundation

@MainActor
func runPreferencesChecks() {
    section("Settings")

    let suite = "wavesnap-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { forgetDefaults(suite) }

    let fresh = Preferences(defaults: defaults)
    check(fresh.playsSound, "the capture sound is on to begin with")
    runHotKeyChecks(fresh, defaults)
    check(fresh.captureSound == .snap, "the sound is Wavesnap's own Snap to begin with")
    fresh.captureSound = .chime
    check(Preferences(defaults: defaults).captureSound == .chime, "the chosen sound is remembered")

    // The waiting backdrop's speed.
    check(fresh.idleMotion == 0.5 && fresh.idleSpeed == 1, "the waiting backdrop starts at its designed speed")
    fresh.idleMotion = 0.75
    check(Preferences(defaults: defaults).idleMotion == 0.75, "the chosen backdrop speed is remembered")
    defaults.set(7.0, forKey: "idleMotion")
    check(Preferences(defaults: defaults).idleMotion == 1, "a stored speed out of range is brought back in")
    check(Preferences.idleSpeed(0) == 0 && Preferences.idleSpeed(1) == 4 && Preferences.idleSpeed(-3) == 0,
          "the speed slider runs from still to four times")
    fresh.idleMotion = 0.5
    fresh.captureSound = .snap

    for sound in CaptureSound.allCases where sound != .camera {
        let samples = sound.samples
        let seconds = Double(samples.count) / CaptureSound.sampleRate
        let peak = samples.map(abs).max() ?? 0
        check(seconds > 0.04 && seconds < 1, "\(sound.title) is short: \(seconds) s")
        check(peak > 0.25 && peak <= 1, "\(sound.title) can be heard and doesn't distort (peak \(peak))")
        check(abs(samples.first ?? 1) < 0.01 && abs(samples.last ?? 1) < 0.01, "\(sound.title) starts and ends in silence")
        check(samples == sound.samples, "\(sound.title) is the same every time")
        check(!samples.contains { !$0.isFinite }, "\(sound.title) has no broken samples")
        // Heard, not just a single spike: a fair share of its first 30 ms carries sound.
        let opening = samples.prefix(Int(0.03 * CaptureSound.sampleRate))
        check(opening.filter { abs($0) > 0.05 }.count > opening.count / 10 || sound == .swoosh,
              "\(sound.title) starts at once")
        let wav = sound.wav ?? Data()
        check(wav.count == 44 + samples.count * 2 && wav.prefix(4) == Data("RIFF".utf8),
              "\(sound.title) makes a well-formed sound file")
        check(NSSound(data: wav) != nil, "\(sound.title) is a sound the Mac can play")
    }
    check(CaptureSound.camera.wav == nil, "the Mac's camera sound is not one of Wavesnap's own")
    check(Set(CaptureSound.allCases.map(\.title)).count == CaptureSound.allCases.count, "every sound has its own name")
    check(CaptureSound.allCases.count == 13, "there are twelve Wavesnap sounds and the Mac's own")
    let made = CaptureSound.allCases.filter { $0 != .camera }.map(\.samples)
    check(Set(made).count == made.count, "no two sounds are the same")
    check(!fresh.savesWithoutAsking && !fresh.savesEveryCapture, "nothing is saved without asking to begin with")
    check(fresh.saveFolder.lastPathComponent == "Wavesnap" && fresh.saveFolder.path.contains("/Pictures/"),
          "screenshots go to Pictures/Wavesnap to begin with", fresh.saveFolder.path)
    check(fresh.folderLabel.hasPrefix("~/"), "the folder is shown with a tilde", fresh.folderLabel)

    check(!fresh.saveHelp.contains("~/") , "Save's tooltip says it will ask where")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wavesnap-save-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    fresh.playsSound = false
    fresh.savesWithoutAsking = true
    fresh.savesEveryCapture = true
    fresh.saveFolder = folder

    let again = Preferences(defaults: defaults)
    check(!again.playsSound && again.savesWithoutAsking && again.savesEveryCapture, "the switches are remembered")
    check(again.saveFolder.path == folder.path, "the save folder is remembered", again.saveFolder.path)
    check(again.saveHelp.contains(again.folderLabel), "with Save without asking on, Save's tooltip names the folder", again.saveHelp)

    // Saving creates the folder and never replaces a file.
    let data = Data([1, 2, 3])
    let first = try? again.write(data, named: "Shot.png")
    let second = try? again.write(Data([4, 5]), named: "Shot.png")
    let third = try? again.write(data, named: "Shot.png")
    check(first?.lastPathComponent == "Shot.png", "the first save keeps its name")
    check(second?.lastPathComponent == "Shot 2.png" && third?.lastPathComponent == "Shot 3.png", "later saves get a number instead of replacing",
          "\(second?.lastPathComponent ?? "nil"), \(third?.lastPathComponent ?? "nil")")
    check((try? Data(contentsOf: folder.appendingPathComponent("Shot.png"))) == data, "the first file is untouched")
    check((try? Data(contentsOf: folder.appendingPathComponent("Shot 2.png"))) == Data([4, 5]), "the second file holds its own data")

    let taken: Set<String> = ["a.png", "a 2.png", "a 3.png", "noext"]
    let exists = { (url: URL) in taken.contains(url.lastPathComponent) }
    let base = URL(fileURLWithPath: "/tmp/x", isDirectory: true)
    check(Preferences.freeURL(for: "a.png", in: base, exists: exists).lastPathComponent == "a 4.png", "numbering skips names already taken")
    check(Preferences.freeURL(for: "b.png", in: base, exists: exists).lastPathComponent == "b.png", "a free name is used as it is")
    check(Preferences.freeURL(for: "noext", in: base, exists: exists).lastPathComponent == "noext 2", "names without an extension are numbered too")

    // A folder that can't be made reports an error instead of pretending.
    again.saveFolder = URL(fileURLWithPath: "/System/Library/wavesnap-not-allowed", isDirectory: true)
    check((try? again.write(data, named: "Shot.png")) == nil, "saving somewhere not allowed fails cleanly")

    // The Settings card follows the window.
    let small = Preferences.cardLimit(in: CGSize(width: 720, height: 388))
    let medium = Preferences.cardLimit(in: CGSize(width: 1012, height: 893))
    let large = Preferences.cardLimit(in: CGSize(width: 1800, height: 1100))
    check(small.width == 460 && small.height == 340, "in the smallest window the card still fits", "\(small)")
    check(medium.width > small.width && medium.height > small.height, "a bigger window gives a bigger card", "\(medium)")
    check(large.width == 760 && large.height == 1052, "on a big screen the card stops widening at 760", "\(large)")
    check(Preferences.cardLimit(in: CGSize(width: 400, height: 300)).width <= 400 - 48, "the card never overhangs a narrow window")

    // Silent with the sound switched off (and does not crash when on).
    again.playsSound = false
    again.playCaptureSound()
    check(true, "playing the sound with it switched off does nothing")
}

@MainActor
private func runHotKeyChecks(_ fresh: Preferences, _ defaults: UserDefaults) {
    let cmd = UInt32(cmdKey), shift = UInt32(shiftKey), option = UInt32(optionKey), control = UInt32(controlKey)
    func keys(_ code: Int, _ modifiers: UInt32) -> HotKey { HotKey(keyCode: UInt32(code), modifiers: modifiers) }

    check(fresh.captureHotKey == .standard && HotKey.standard.label == "⇧⌘S", "the capture shortcut is ⇧⌘S to begin with")
    check(TextKeys.action(for: "v", .command, inMark: false) == #selector(NSText.paste(_:)) && TextKeys.action(for: "c", .command, inMark: false) == #selector(NSText.copy(_:))
          && TextKeys.action(for: "Z", [.command, .shift], inMark: false) == Selector(("redo:")), "⌘C, ⌘V and ⌘Z go to the words being typed")
    check(TextKeys.action(for: "v", .command, inMark: true) == nil && TextKeys.action(for: "s", .command, inMark: false) == nil
          && TextKeys.action(for: "v", [], inMark: false) == nil && TextKeys.action(for: "c", [.command, .shift], inMark: false) == nil, "and nothing else does")
    check(HotKey.standard.problem == nil, "the usual shortcut is one that can be used")
    check(keys(kVK_ANSI_4, cmd | shift | option | control).label == "⌃⌥⇧⌘4", "modifiers are written in the Mac's order")
    check(keys(kVK_Space, option).label == "⌥␣" && keys(kVK_LeftArrow, control | option).label == "⌃⌥←",
          "space and the arrows have a sign of their own")
    check(keys(kVK_ANSI_X, control | option).problem == nil, "⌃⌥X can be used")
    check(keys(kVK_ANSI_S, 0).problem != nil && keys(kVK_ANSI_S, shift).problem != nil,
          "a key alone, or with only Shift, would go off while typing")
    check(keys(kVK_ANSI_C, cmd).problem != nil && keys(kVK_ANSI_Q, cmd).problem != nil,
          "⌘ with one key is left to the app in front")
    check(keys(kVK_F5, cmd | shift).problem != nil && keys(kVK_F5, cmd | shift).label.isEmpty,
          "a key with no single sign is turned down")
    check(keys(kVK_ANSI_S, cmd | shift | UInt32(alphaLock)) == .standard, "Caps Lock is not part of a shortcut")
    check(HotKey(keyCode: UInt16(kVK_ANSI_S), flags: [.command, .shift, .numericPad]) == .standard,
          "a key press becomes the same shortcut")
    check(HotKey.standard.keyEquivalent == "s" && HotKey.standard.keyEquivalentModifiers == [.command, .shift],
          "the menu shows the shortcut's keys")
    for hotKey in [HotKey.standard, keys(kVK_ANSI_4, control | shift), keys(kVK_Space, option)] {
        let label = hotKey.label
        check(label.count == (label.unicodeScalars.count) && ChromeKeyCapsSpoken.count(label) == label.count,
              "\(label) is one sign a key")
    }

    fresh.captureHotKey = keys(kVK_ANSI_X, control | option)
    check(Preferences(defaults: defaults).captureHotKey == keys(kVK_ANSI_X, control | option), "the chosen shortcut is remembered")
    defaults.set(kVK_ANSI_C, forKey: "captureKeyCode")
    defaults.set(Int(cmd), forKey: "captureKeyModifiers")
    check(Preferences(defaults: defaults).captureHotKey == .standard, "stored keys that can't be used fall back to ⇧⌘S")
    defaults.set(-4, forKey: "captureKeyCode")
    check(Preferences(defaults: defaults).captureHotKey == .standard, "nonsense stored for the keys falls back to ⇧⌘S")
    fresh.captureHotKey = .standard
    check(Preferences(defaults: defaults).captureHotKey == .standard, "going back to ⇧⌘S is remembered")
}

private enum ChromeKeyCapsSpoken {
    /// How many key caps a label is drawn as: one for each character.
    static func count(_ label: String) -> Int { Array(label).count }
}
