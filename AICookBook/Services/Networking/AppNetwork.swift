//
//  AppNetwork.swift
//  CraveCircle
//
//  Created by CraveCircle team.
//
//  The one URLSession the app uses (guardrail G32). `AppNetwork.session` lets a call wait 60 s
//  for a server that has gone quiet, which on a weak network looks like a hung app
//  (2026-12-26). Here a quiet connection gives up after 20 s; a long upload or download may
//  run up to 10 min while data keeps moving. A call that needs a different limit sets
//  `timeoutInterval` on its own request.
//

import Foundation

enum AppNetwork {
    nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = false
        config.urlCache = URLCache.shared
        return URLSession(configuration: config)
    }()
}
