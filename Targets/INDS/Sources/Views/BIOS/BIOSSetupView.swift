import SwiftUI

struct BIOSSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isImporting = false
    @State private var importError: String?
    @State private var installed = Set(BIOSFileKind.allCases.filter { BIOSManager.isInstalled($0) })
    @State private var isImportingFont = false
    @State private var hasSystemFont = FileManager.default.fileExists(atPath: Self.systemFontURL.path)
    @AppStorage(SystemFontTuning.sizeKey) private var fontSize = 100
    @AppStorage(SystemFontTuning.widthKey) private var fontWidth = 100
    @AppStorage(SystemFontTuning.lineKey) private var fontLine = 0
    @AppStorage(SystemFontTuning.baselineKey) private var fontBaseline = 0
    @AppStorage(SystemFontTuning.monoKey) private var fontMono = false

    /// Where the 3D core looks for a font dumped from the player's own console
    /// (patch 0004 makes it win over the built-in replacement).
    static var systemFontURL: URL {
        URL.documentsDirectory.appendingPathComponent("System/sysdata/shared_font.bin")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("BIOS/firmware files are optional. Nostalgo can boot and run almost any game using a built-in compatibility BIOS. Importing real dumps from your own console can improve compatibility for a few games. Nostalgo does not include or download BIOS files.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    // An encrypted retail dump cannot boot without the ARM7
                    // BIOS: the built-in one has no decryption key.
                    Text("Encrypted game files need bios7.bin to start.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Section("Optional files") {
                    ForEach(BIOSFileKind.allCases) { kind in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.rawValue)
                                    .font(.headline)
                                Text(kind.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: installed.contains(kind) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(installed.contains(kind) ? .green : .secondary)
                        }
                    }
                }

                Section {
                    HStack {
                        Text("shared_font.bin").font(.headline)
                        Spacer()
                        Image(systemName: hasSystemFont ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(hasSystemFont ? .green : .secondary)
                    }
                    Button {
                        isImportingFont = true
                    } label: {
                        Label("Import System Font", systemImage: "textformat")
                    }
                    .fileImporter(isPresented: $isImportingFont, allowedContentTypes: [.data]) { result in
                        importSystemFont(result)
                    }
                } header: {
                    Text("System font for 3D games")
                } footer: {
                    Text("Fixes garbled text in some Japanese games. Use shared_font.bin or cbf_std.bcfnt(.lz) dumped from your own console.")
                }

                Section {
                    Stepper(value: $fontSize, in: 60...120, step: 5) {
                        LabeledContent("Text size", value: "\(fontSize) %")
                    }
                    Stepper(value: $fontWidth, in: 50...120, step: 5) {
                        LabeledContent("Text width", value: "\(fontWidth) %")
                    }
                    Stepper(value: $fontLine, in: -10...10) {
                        LabeledContent("Line spacing", value: fontLine.formatted(.number.sign(strategy: .always(includingZero: false))) + " px")
                    }
                    Stepper(value: $fontBaseline, in: -6...6) {
                        LabeledContent("Text position (down)", value: fontBaseline.formatted(.number.sign(strategy: .always(includingZero: false))) + " px")
                    }
                    Toggle("Fixed-width letters", isOn: $fontMono)
                    Button("Reset Text Settings") {
                        SystemFontTuning.envKeys.forEach { UserDefaults.standard.removeObject(forKey: $0.key) }
                    }
                } header: {
                    Text("Game text (3D games)")
                } footer: {
                    Text("If text spills out of its boxes, make it smaller or narrower. Applies the next time you start a 3D game.")
                }

                Section {
                    Button {
                        isImporting = true
                    } label: {
                        Label("Import BIOS/Firmware Files", systemImage: "square.and.arrow.down")
                    }
                } footer: {
                    Text("Accepted names: bios7.bin, bios9.bin, firmware.bin. Files are validated by expected size and stored locally inside the app container.")
                }
            }
            .navigationTitle("BIOS Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.ndsBIOS],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert("BIOS Import Failed", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? NSLocalizedString("The selected file could not be imported.", comment: "BIOS import failure alert: fallback when the error carries no message"))
        }
    }

    private func importSystemFont(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // shared_font.bin as is, or the bare font from the system archive (cbf_std.bcfnt, or its .lz).
        guard let raw = try? Data(contentsOf: url), let data = SystemFontTuning.sharedFontBin(from: raw) else {
            importError = NSLocalizedString("That file isn't a system font dump (shared_font.bin).", comment: "System font import error")
            return
        }
        do {
            try FileManager.default.createDirectory(at: Self.systemFontURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: Self.systemFontURL, options: .atomic)
            hasSystemFont = true
        } catch {
            importError = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var lastError: Error?
            for url in urls {
                do {
                    let kind = try BIOSManager.importFile(from: url)
                    installed.insert(kind)
                } catch {
                    lastError = error
                    debugLog("BIOS import failed for \(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            importError = lastError?.localizedDescription
            NotificationCenter.default.post(name: .biosFilesChanged, object: nil)
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

/// Game-text metrics for the 3D core's shared font (patch 0013 reads the env vars) and
/// conversion of the font files players actually end up with into shared_font.bin.
enum SystemFontTuning {
    static let sizeKey = "eDuo3DSFontSize", widthKey = "eDuo3DSFontWidth", lineKey = "eDuo3DSFontLine",
               baselineKey = "eDuo3DSFontBaseline", monoKey = "eDuo3DSFontMono"
    static let envKeys: KeyValuePairs<String, String> = [
        sizeKey: "EDUO_3DS_FONT_SIZE", widthKey: "EDUO_3DS_FONT_WIDTH", lineKey: "EDUO_3DS_FONT_LINE",
        baselineKey: "EDUO_3DS_FONT_BASELINE", monoKey: "EDUO_3DS_FONT_MONO",
    ]

    private static let maxSize = 0x332000 // the console's shared font memory

    /// shared_font.bin (0x80-byte header, then CFNT/CFNU) from a dump, a bare cbf_std.bcfnt,
    /// or its LZ11-compressed cbf_std.bcfnt.lz. nil if it is none of these.
    static func sharedFontBin(from d: Data) -> Data? {
        let d = Data(d) // index from 0
        func magic(at o: Int) -> Bool {
            d.count > o + 4 && [Data("CFNT".utf8), Data("CFNU".utf8)].contains(d.subdata(in: o..<o + 4))
        }
        if magic(at: 0x80) { return d.count <= maxSize ? d : nil }
        let font: Data
        if magic(at: 0) { font = d } else if d.first == 0x11, let out = lz11(d), out.starts(with: Data("CFNT".utf8)) { font = out } else { return nil }
        guard font.count + 0x80 <= maxSize else { return nil }
        // Header as the console fills it: status 2 = loaded, region 1 = JPN, decompressed size.
        var bin = Data(count: 0x80)
        bin.withUnsafeMutableBytes { p in
            p.storeBytes(of: UInt32(2).littleEndian, toByteOffset: 0, as: UInt32.self)
            p.storeBytes(of: UInt32(1).littleEndian, toByteOffset: 4, as: UInt32.self)
            p.storeBytes(of: UInt32(font.count).littleEndian, toByteOffset: 8, as: UInt32.self)
        }
        bin.append(font)
        bin[0x83] = UInt8(ascii: "U") // CFNT -> CFNU, as the system loader does
        return bin
    }

    /// Nintendo LZ11 (24-bit size header), as Azahar's DecompressLZ11.
    static func lz11(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 4, b[0] == 0x11 else { return nil }
        let size = Int(b[1]) | Int(b[2]) << 8 | Int(b[3]) << 16
        guard size > 0, size <= maxSize else { return nil }
        var out = [UInt8](); out.reserveCapacity(size)
        var p = 4
        while out.count < size {
            guard p < b.count else { return nil }
            let flags = b[p]; p += 1
            for i in 0..<8 where out.count < size {
                if flags & (0x80 >> i) == 0 {
                    guard p < b.count else { return nil }
                    out.append(b[p]); p += 1
                    continue
                }
                guard p + 1 < b.count else { return nil }
                let ind = Int(b[p] >> 4)
                var len: Int, disp: Int
                switch ind {
                case 0:
                    guard p + 2 < b.count else { return nil }
                    len = (Int(b[p] & 0xF) << 4 | Int(b[p + 1] >> 4)) + 0x11
                    disp = (Int(b[p + 1] & 0xF) << 8 | Int(b[p + 2])) + 1; p += 3
                case 1:
                    guard p + 3 < b.count else { return nil }
                    len = (Int(b[p] & 0xF) << 12 | Int(b[p + 1]) << 4 | Int(b[p + 2] >> 4)) + 0x111
                    disp = (Int(b[p + 2] & 0xF) << 8 | Int(b[p + 3])) + 1; p += 4
                default:
                    len = ind + 1
                    disp = (Int(b[p] & 0xF) << 8 | Int(b[p + 1])) + 1; p += 2
                }
                guard disp <= out.count else { return nil }
                for _ in 0..<len where out.count < size { out.append(out[out.count - disp]) }
            }
        }
        return Data(out)
    }
}
