//
//  Storage.swift
//  File helpers adapted from Hoshi Reader's BookStorage, plus small extensions it relies on.
//
//  Copyright © 2026 Manhhao.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import CxxStdlib
import Foundation
import SwiftUI

enum BookStorage {
    /// Application Support/Hoshi: survives app updates, so dictionaries and settings stay.
    static func getAppDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = base.appendingPathComponent("Hoshi", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @discardableResult
    static func copySecurityScopedFile(from fileURL: URL, to destinationPath: String? = nil) throws -> URL {
        let accessing = fileURL.startAccessingSecurityScopedResource()
        defer { if accessing { fileURL.stopAccessingSecurityScopedResource() } }
        return try copyFile(from: fileURL, to: destinationPath ?? fileURL.lastPathComponent)
    }

    @discardableResult
    static func copyFile(from fileURL: URL, to destinationPath: String) throws -> URL {
        let destination = try getAppDirectory().appendingPathComponent(destinationPath)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: fileURL, to: destination)
        return destination
    }

    static func delete(at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func save<T: Encodable>(_ object: T, inside directory: URL, as fileName: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(object).write(to: directory.appendingPathComponent(fileName), options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

extension String {
    // https://github.com/Aidoku/Aidoku/commit/6c55a73d84d322ac36df35815b888edd5fcacdbe
    init(_ cxxString: std.string) {
        let buffer = UnsafeBufferPointer<CChar>(
            start: cxxString.__c_strUnsafe(),
            count: cxxString.size()
        )
        self = buffer.withMemoryRebound(to: UInt8.self) {
            String(bytes: $0, encoding: .utf8) ?? ""
        }
        withExtendedLifetime(cxxString) {}
    }
}

extension URL {
    mutating func excludeFromBackup() throws {
        var resource = URLResourceValues()
        resource.isExcludedFromBackup = true
        try setResourceValues(resource)
    }
}

struct LoadingOverlay: View {
    let message: String

    init(_ message: String = "Loading...") {
        self.message = message
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.2)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(message)
                    .lineLimit(1)
            }
            .padding(24)
            .glassEffect()
            .padding(24)
        }
    }
}
