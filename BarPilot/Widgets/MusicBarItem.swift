//
//  MusicBarItem.swift
//  BarPilot
//
//  Created by Daniel Apatin on 05.05.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa
import ScriptingBridge

class MusicBarItem: CustomButtonTouchBarItem {
    private enum Player: String, CaseIterable {
        case music = "com.apple.Music"
        case spotify = "com.spotify.client"
        case vox = "com.coppertino.Vox"
        case chrome = "com.google.Chrome"
        case safari = "com.apple.Safari"
    }

    private let interval: TimeInterval
    private let disableMarquee: Bool
    private var songTitle: String?
    private var marqueeTimer: Timer?
    private var pollTimer: Timer?

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, disableMarquee: Bool) {
        self.interval = max(1, interval)
        self.disableMarquee = disableMarquee

        super.init(identifier: identifier, title: "⏳")
        showLoadingPlaceholder()
        isBordered = false

        actions = [
            ItemAction(trigger: .singleTap) { [weak self] in self?.playPause() },
            ItemAction(trigger: .doubleTap) { [weak self] in self?.previousTrack() },
            ItemAction(trigger: .longTap) { [weak self] in self?.nextTrack() },
        ]

        pollTimer = Timer.widgetTimer(every: self.interval) { [weak self] in self?.updatePlayer() }
        updatePlayer()
    }

    deinit {
        marqueeTimer?.invalidate()
        pollTimer?.invalidate()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func marquee() {
        let str = title
        guard str.count > 10 else { return }
        let second = str.index(after: str.startIndex)
        title = String(str[second...]) + String(str[str.startIndex])
    }

    private func stopMarquee() {
        marqueeTimer?.invalidate()
        marqueeTimer = nil
    }

    private func playPause() {
        for player in Player.allCases {
            guard let app = SBApplication(bundleIdentifier: player.rawValue), app.isRunning else { continue }
            switch player {
            case .spotify:
                (app as SpotifyApplication).playpause?()
                return
            case .music:
                (app as MusicApplication).playpause?()
                return
            case .vox:
                (app as VoxApplication).playpause?()
                return
            case .safari:
                if runSafariJS(on: app as SafariApplication, selectors: [
                    ("https://music.yandex.ru", "document.getElementsByClassName('player-controls__btn_play')[0].click()"),
                    ("https://vk.com/audios", "document.getElementsByClassName('audio_page_player_play')[0].click()"),
                    ("https://vk.com/music", "document.getElementsByClassName('audio_page_player_play')[0].click()"),
                    ("https://www.youtube.com/watch", "document.getElementById('movie_player').click()"),
                ]) {
                    return
                }
            case .chrome:
                continue
            }
        }
    }

    private func nextTrack() {
        for player in Player.allCases {
            guard let app = SBApplication(bundleIdentifier: player.rawValue), app.isRunning else { continue }
            switch player {
            case .spotify:
                (app as SpotifyApplication).nextTrack?()
                updatePlayer()
                return
            case .music:
                (app as MusicApplication).nextTrack?()
                updatePlayer()
                return
            case .vox:
                (app as VoxApplication).next?()
                updatePlayer()
                return
            case .safari:
                if runSafariJS(on: app as SafariApplication, selectors: [
                    ("https://music.yandex.ru", "document.getElementsByClassName('player-controls__btn_next')[0].click()"),
                    ("https://vk.com/audios", "document.getElementsByClassName('audio_page_player_next')[0].click()"),
                    ("https://vk.com/music", "document.getElementsByClassName('audio_page_player_next')[0].click()"),
                    ("https://www.youtube.com/watch", "document.getElementsByClassName('ytp-next-button')[0].click()"),
                ]) {
                    updatePlayer()
                    return
                }
            case .chrome:
                continue
            }
        }
    }

    private func previousTrack() {
        for player in Player.allCases {
            guard let app = SBApplication(bundleIdentifier: player.rawValue), app.isRunning else { continue }
            switch player {
            case .spotify:
                (app as SpotifyApplication).previousTrack?()
                updatePlayer()
                return
            case .music:
                (app as MusicApplication).previousTrack?()
                updatePlayer()
                return
            case .vox:
                (app as VoxApplication).previous?()
                updatePlayer()
                return
            case .safari, .chrome:
                continue
            }
        }
    }

    private func runSafariJS(on safari: SafariApplication, selectors: [(prefix: String, script: String)]) -> Bool {
        let windows = safari.windows?().compactMap { $0 as? SafariWindow } ?? []
        for window in windows {
            let tabs = window.tabs?().compactMap { $0 as? SafariTab } ?? []
            for tab in tabs {
                guard let url = tab.URL else { continue }
                if let match = selectors.first(where: { url.hasPrefix($0.prefix) }) {
                    _ = safari.doJavaScript?(match.script, in: tab)
                    return true
                }
            }
        }
        return false
    }

    private func browserTrackTitle(from safari: SafariApplication) -> String? {
        let prefixes = ["https://music.yandex.ru", "https://vk.com/audios", "https://vk.com/music", "https://www.youtube.com/watch"]
        let windows = safari.windows?().compactMap { $0 as? SafariWindow } ?? []
        for window in windows {
            let tabs = window.tabs?().compactMap { $0 as? SafariTab } ?? []
            for tab in tabs {
                guard let url = tab.URL, prefixes.contains(where: { url.hasPrefix($0) }),
                      let name = tab.name?.ifNotEmpty else { continue }
                return name
            }
        }
        return nil
    }

    private func browserTrackTitle(from chrome: GoogleChromeApplication) -> String? {
        let windows = chrome.windows?().compactMap { $0 as? GoogleChromeWindow } ?? []
        for window in windows {
            let tabs = window.tabs?().compactMap { $0 as? GoogleChromeTab } ?? []
            for tab in tabs {
                guard let url = tab.URL, let tabTitle = tab.title?.ifNotEmpty else { continue }
                if url.hasPrefix("https://music.yandex.ru") {
                    if !tabTitle.hasSuffix("на Яндекс.Музыке") { return tabTitle }
                } else if url.hasPrefix("https://vk.com/audios")
                    || url.hasPrefix("https://vk.com/music")
                    || url.hasPrefix("https://www.youtube.com/watch") {
                    return tabTitle
                }
            }
        }
        return nil
    }

    private func currentTrackTitle() -> String? {
        for player in Player.allCases {
            guard let app = SBApplication(bundleIdentifier: player.rawValue), app.isRunning else { continue }
            let candidate: String?
            switch player {
            case .spotify: candidate = (app as SpotifyApplication).title.ifNotEmpty
            case .music: candidate = (app as MusicApplication).title.ifNotEmpty
            case .vox: candidate = (app as VoxApplication).title.ifNotEmpty
            case .safari: candidate = browserTrackTitle(from: app as SafariApplication)
            case .chrome: candidate = browserTrackTitle(from: app as GoogleChromeApplication)
            }
            if let candidate {
                return candidate
            }
        }
        return nil
    }

    private func updatePlayer() {
        let nextTitle = currentTrackTitle()
        guard nextTitle != songTitle else { return }
        songTitle = nextTitle
        stopMarquee()

        if let nextTitle {
            if disableMarquee {
                title = " " + nextTitle
            } else {
                title = " " + nextTitle + "     "
                marqueeTimer = Timer.widgetTimer(every: 0.25) { [weak self] in self?.marquee() }
            }
            image = IconLibrary.image(named: "music-note")
        } else {
            image = nil
            title = ""
        }
    }
}

private func formatTrack(artist: String?, name: String?) -> String {
    let a = artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if a.isEmpty && n.isEmpty { return "" }
    if a.isEmpty { return n }
    if n.isEmpty { return a }
    return "\(a) — \(n)"
}

@objc private protocol SpotifyApplication {
    @objc optional var currentTrack: SpotifyTrack { get }
    @objc optional func nextTrack()
    @objc optional func previousTrack()
    @objc optional func playpause()
}
extension SBApplication: SpotifyApplication {}

@objc private protocol SpotifyTrack {
    @objc optional var artist: String { get }
    @objc optional var name: String { get }
}
extension SBObject: SpotifyTrack {}

private extension SpotifyApplication {
    var title: String { formatTrack(artist: currentTrack?.artist, name: currentTrack?.name) }
}

@objc private protocol MusicApplication {
    @objc optional var currentTrack: MusicTrack { get }
    @objc optional func playpause()
    @objc optional func nextTrack()
    @objc optional func previousTrack()
}
extension SBApplication: MusicApplication {}

@objc private protocol MusicTrack {
    @objc optional var artist: String { get }
    @objc optional var name: String { get }
}
extension SBObject: MusicTrack {}

private extension MusicApplication {
    var title: String { formatTrack(artist: currentTrack?.artist, name: currentTrack?.name) }
}

@objc private protocol VoxApplication {
    @objc optional func playpause()
    @objc optional func next()
    @objc optional func previous()
    @objc optional var track: String { get }
    @objc optional var artist: String { get }
}
extension SBApplication: VoxApplication {}

private extension VoxApplication {
    var title: String { formatTrack(artist: artist, name: track) }
}

@objc private protocol SafariApplication {
    @objc optional func windows() -> SBElementArray
    @objc optional func doJavaScript(_ x: String!, in in_: Any!) -> Any
}
extension SBApplication: SafariApplication {}

@objc private protocol SafariWindow {
    @objc optional func tabs() -> SBElementArray
}
extension SBObject: SafariWindow {}

@objc private protocol SafariTab {
    @objc optional var URL: String { get }
    @objc optional var name: String { get }
}
extension SBObject: SafariTab {}

@objc private protocol GoogleChromeApplication {
    @objc optional func windows() -> SBElementArray
}
extension SBApplication: GoogleChromeApplication {}

@objc private protocol GoogleChromeWindow {
    @objc optional func tabs() -> SBElementArray
}
extension SBObject: GoogleChromeWindow {}

@objc private protocol GoogleChromeTab {
    @objc optional var URL: String { get }
    @objc optional var title: String { get }
}
extension SBObject: GoogleChromeTab {}
