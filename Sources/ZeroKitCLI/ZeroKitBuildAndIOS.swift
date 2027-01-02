import Darwin
import Foundation

extension ZeroKitCLI {
    // MARK: - Generic macOS App Bundling & Release (`zerokit build`)

    static func runBuild(_ args: [String]) -> Int32 {
        var projectDirArg: String? = nil
        var release = false
        var isMenuBar = false
        var nameOverride: String? = nil
        var bundleIDOverride: String? = nil
        var versionOverride: String? = nil
        var buildNumberOverride: String? = nil
        var signIdentity: String? = nil
        var notarizeProfile: String? = nil
        var asJSON = false

        var i = 0
        while i < args.count {
            let a = args[i]
            func nextVal(_ flag: String) -> String? {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
                    fputs("zerokit build: \(flag) requires a value.\n", stderr)
                    return nil
                }
                i += 1
                return args[i]
            }
            switch a {
            case "--release": release = true
            case "--menubar": isMenuBar = true
            case "--name":
                guard let v = nextVal("--name") else { return 2 }
                nameOverride = v
            case "--bundle-id":
                guard let v = nextVal("--bundle-id") else { return 2 }
                bundleIDOverride = v
            case "--version":
                guard let v = nextVal("--version") else { return 2 }
                versionOverride = v
            case "--build-number":
                guard let v = nextVal("--build-number") else { return 2 }
                buildNumberOverride = v
            case "--sign":
                guard let v = nextVal("--sign") else { return 2 }
                signIdentity = v
            case "--notarize":
                guard let v = nextVal("--notarize") else { return 2 }
                notarizeProfile = v
            case "--json": asJSON = true
            default:
                if a.hasPrefix("--") {
                    fputs("zerokit build: unknown option '\(a)'.\n", stderr)
                    return 2
                }
                if projectDirArg != nil {
                    fputs("zerokit build: unexpected extra positional argument '\(a)'.\n", stderr)
                    return 2
                }
                projectDirArg = a
            }
            i += 1
        }

        if notarizeProfile != nil && signIdentity == nil {
            fputs("zerokit build: --notarize requires --sign <identity>.\n", stderr)
            return 2
        }

        let projectDir = projectDirArg.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).standardizedFileURL
        let manifest = ZeroKitManifest.findManifestURL(startingAt: projectDir).flatMap { ZeroKitManifest.load(from: $0) }
        let appName = nameOverride ?? manifest?.appName ?? projectDir.lastPathComponent
        guard isSafeSinglePathComponent(appName) else {
            fputs("zerokit build: invalid app/product name '\(appName)' (must be a single safe path component).\n", stderr)
            return 2
        }
        let bundleID = bundleIDOverride ?? manifest?.bundleId ?? "dev.zerokit.\(appName.lowercased().filter { $0.isLetter || $0.isNumber })"
        let minMacOS = manifest?.minMacOS ?? "14.0"

        let buildConfig = release ? "release" : "debug"
        let buildRes = runShell("/usr/bin/env", ["swift", "build", "-c", buildConfig, "--product", appName], cwd: projectDir)
        guard buildRes.exitCode == 0 else {
            fputs("swift build failed:\n\(buildRes.stderr)\n\(buildRes.stdout)\n", stderr)
            return buildRes.exitCode
        }

        let binPathRes = runShell("/usr/bin/env", ["swift", "build", "-c", buildConfig, "--show-bin-path"], cwd: projectDir)
        guard binPathRes.exitCode == 0 else {
            fputs("swift build --show-bin-path failed:\n\(binPathRes.stderr)\n\(binPathRes.stdout)\n", stderr)
            return binPathRes.exitCode
        }
        let binDir = binPathRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !binDir.isEmpty else {
            fputs("swift build --show-bin-path returned an empty path.\n", stderr)
            return 1
        }
        let exeURL = URL(fileURLWithPath: binDir).appendingPathComponent(appName).standardizedFileURL
        guard FileManager.default.fileExists(atPath: exeURL.path) else {
            fputs("Built executable not found at \(exeURL.path)\n", stderr)
            return 1
        }

        let outputBaseDir = projectDir.appendingPathComponent(".build/\(buildConfig)", isDirectory: true).standardizedFileURL
        let appBundleURL = outputBaseDir.appendingPathComponent("\(appName).app", isDirectory: true).standardizedFileURL
        guard appBundleURL.deletingLastPathComponent().path == outputBaseDir.path else {
            fputs("zerokit build: resolved output bundle escapes build directory.\n", stderr)
            return 2
        }
        let stagingDirURL = outputBaseDir.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        let stagingBundleURL = stagingDirURL.appendingPathComponent("\(appName).app", isDirectory: true)
        let contentsURL = stagingBundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSDir = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        let resourcesDir = contentsURL.appendingPathComponent("Resources", isDirectory: true)
        let fm = FileManager.default
        var preserveStagingForBackupRecovery = false
        defer {
            if !preserveStagingForBackupRecovery && fm.fileExists(atPath: stagingDirURL.path) {
                try? fm.removeItem(at: stagingDirURL)
            }
        }

        do {
            try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
            try fm.copyItem(at: exeURL, to: macOSDir.appendingPathComponent(appName))

            // Copy only SwiftPM resource bundles belonging to the selected product's targets
            // or its transitive external package dependencies (never unrelated sibling products).
            let bundleMatcher = resolveProductBundleMatcher(projectDir: projectDir, productName: appName)
            let binEntries = try fm.contentsOfDirectory(atPath: binDir)
            for entry in binEntries where entry.hasSuffix(".bundle") {
                let stem = String(entry.dropLast(".bundle".count))
                guard bundleMatcher.matches(bundleStem: stem) else { continue }
                let src = URL(fileURLWithPath: binDir).appendingPathComponent(entry)
                let dst = resourcesDir.appendingPathComponent(entry)
                try fm.copyItem(at: src, to: dst)
            }

            let shortVersion = versionOverride ?? "1.0"
            let buildNumber = buildNumberOverride ?? "1"
            var plistDict: [String: Any] = [
                "CFBundleExecutable": appName,
                "CFBundleIdentifier": bundleID,
                "CFBundleName": appName,
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": shortVersion,
                "CFBundleVersion": buildNumber,
                "LSMinimumSystemVersion": minMacOS,
                "NSHighResolutionCapable": true
            ]
            if isMenuBar {
                plistDict["LSUIElement"] = true
            }
            let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
            try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"), options: .atomic)
        } catch {
            fputs("Bundle assembly failed: \(error.localizedDescription)\n", stderr)
            return 1
        }

        // Complete signing, notarization, and stapling inside staging BEFORE promoting final artifacts
        // so any failure leaves previously valid `.app` / `.zip` outputs untouched.
        var signArgs = ["--force", "--deep", "--sign", signIdentity ?? "-"]
        if signIdentity != nil {
            signArgs.append(contentsOf: ["--options", "runtime", "--timestamp"])
        }
        signArgs.append(stagingBundleURL.path)
        let signRes = runShell("/usr/bin/codesign", signArgs, cwd: projectDir)
        guard signRes.exitCode == 0 else {
            fputs("codesign failed:\n\(signRes.stderr)\n", stderr)
            return signRes.exitCode
        }

        var notarized = false
        var stagedFinalZipURL: URL? = nil
        if let profile = notarizeProfile {
            let stagedSubmitZipURL = stagingDirURL.appendingPathComponent("\(appName)-submit.zip")
            let zipRes = runShell("/usr/bin/ditto", ["-c", "-k", "--keepParent", stagingBundleURL.path, stagedSubmitZipURL.path], cwd: projectDir)
            guard zipRes.exitCode == 0 else {
                fputs("ditto zip failed:\n\(zipRes.stderr)\n", stderr)
                return zipRes.exitCode
            }
            let subRes = runShell("/usr/bin/xcrun", ["notarytool", "submit", stagedSubmitZipURL.path, "--keychain-profile", profile, "--wait"], cwd: projectDir)
            guard subRes.exitCode == 0 else {
                fputs("notarytool failed:\n\(subRes.stdout)\n\(subRes.stderr)\n", stderr)
                return subRes.exitCode
            }
            let stapleRes = runShell("/usr/bin/xcrun", ["stapler", "staple", stagingBundleURL.path], cwd: projectDir)
            guard stapleRes.exitCode == 0 else {
                fputs("stapler failed:\n\(stapleRes.stdout)\n\(stapleRes.stderr)\n", stderr)
                return stapleRes.exitCode
            }
            let stapledZipURL = stagingDirURL.appendingPathComponent("\(appName).zip")
            let rezipRes = runShell("/usr/bin/ditto", ["-c", "-k", "--keepParent", stagingBundleURL.path, stapledZipURL.path], cwd: projectDir)
            guard rezipRes.exitCode == 0 else {
                fputs("ditto post-staple zip failed:\n\(rezipRes.stderr)\n", stderr)
                return rezipRes.exitCode
            }
            stagedFinalZipURL = stapledZipURL
            notarized = true
        }

        // Promote staged `.app` (and notarized `.zip` when requested) transactionally so a failure
        // promoting the ZIP rolls back any replaced `.app` backup instead of leaving mismatched outputs.
        let backupAppURL = stagingDirURL.appendingPathComponent("\(appName).app.backup", isDirectory: true)
        var movedOriginalAppToBackup = false
        var promotedNewApp = false
        do {
            if fm.fileExists(atPath: appBundleURL.path) {
                try fm.moveItem(at: appBundleURL, to: backupAppURL)
                movedOriginalAppToBackup = true
            }
            try fm.moveItem(at: stagingBundleURL, to: appBundleURL)
            promotedNewApp = true
            if let stagedFinalZipURL {
                let zipURL = outputBaseDir.appendingPathComponent("\(appName).zip").standardizedFileURL
                if fm.fileExists(atPath: zipURL.path) {
                    _ = try fm.replaceItemAt(zipURL, withItemAt: stagedFinalZipURL)
                } else {
                    try fm.moveItem(at: stagedFinalZipURL, to: zipURL)
                }
            }
        } catch {
            if promotedNewApp {
                try? fm.removeItem(at: appBundleURL)
            }
            if movedOriginalAppToBackup, fm.fileExists(atPath: backupAppURL.path) {
                do {
                    try fm.moveItem(at: backupAppURL, to: appBundleURL)
                } catch let restoreError {
                    preserveStagingForBackupRecovery = true
                    fputs(
                        "Failed to promote staged release artifacts (\(error.localizedDescription)) AND failed to restore previous bundle (\(restoreError.localizedDescription)). Previous bundle preserved at: \(backupAppURL.path)\n",
                        stderr
                    )
                    return 1
                }
            }
            fputs("Failed to promote staged release artifacts to \(appBundleURL.path): \(error.localizedDescription)\n", stderr)
            return 1
        }

        if asJSON {
            let out: [String: Any] = [
                "ok": true,
                "appName": appName,
                "bundleId": bundleID,
                "configuration": buildConfig,
                "bundlePath": appBundleURL.path,
                "signedWith": signIdentity ?? "ad-hoc",
                "notarized": notarized
            ]
            if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
               let s = String(data: data, encoding: .utf8) {
                print(s)
            }
        } else {
            print("Built \(appBundleURL.path) (\(buildConfig), sign=\(signIdentity ?? "ad-hoc"), notarized=\(notarized))")
        }
        return 0
    }

    // MARK: - First-Class Downstream & Repo iOS CLI (`zerokit ios`)

    static func runIOS(_ args: [String]) -> Int32 {
        guard let sub = args.first else {
            print("""
            Usage: swift run zerokit ios <doctor|sim|test|release> [<ProjectDir>] [options]

            Subcommands:
              doctor                     Check Xcode, iOS/Simulator SDKs, runtimes, booted sims, connected devices
              sim [<Dir>] [--no-launch]  Build iOS Simulator target (and install/launch Showcase app unless --no-launch)
              test [<Dir>]               Compile & run iOS tests on an iOS Simulator
              release [<Dir>]            Build release iOS archive (requires Scripts/build-ios-testflight.sh)
            """)
            return 0
        }

        let rest = Array(args.dropFirst())
        var asJSON = false
        var noLaunch = false
        var projectDirArg: String? = nil
        for a in rest {
            switch a {
            case "--json":
                asJSON = true
            case "--no-launch":
                guard sub == "sim" else {
                    fputs("zerokit ios \(sub): option '--no-launch' is only valid for 'sim'.\n", stderr)
                    return 2
                }
                noLaunch = true
            default:
                if a.hasPrefix("-") {
                    fputs("zerokit ios \(sub): unknown option '\(a)'.\n", stderr)
                    return 2
                }
                if projectDirArg != nil {
                    fputs("zerokit ios \(sub): unexpected extra positional argument '\(a)'.\n", stderr)
                    return 2
                }
                projectDirArg = a
            }
        }
        let projectDir = projectDirArg.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).standardizedFileURL

        switch sub {
        case "doctor":
            return runIOSDoctor(projectDir: projectDir, asJSON: asJSON)
        case "sim":
            return runIOSSim(projectDir: projectDir, noLaunch: noLaunch, asJSON: asJSON)
        case "test":
            return runIOSTest(projectDir: projectDir, asJSON: asJSON)
        case "release":
            let tfScript = projectDir.appendingPathComponent("Scripts/build-ios-testflight.sh")
            if FileManager.default.fileExists(atPath: tfScript.path) {
                let res = runShell("/bin/bash", [tfScript.path], cwd: projectDir)
                if asJSON {
                    let payload: [String: Any] = [
                        "ok": res.exitCode == 0,
                        "projectDir": projectDir.path,
                        "script": tfScript.path,
                        "tail": String((res.stdout + "\n" + res.stderr).suffix(1200))
                    ]
                    if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                       let s = String(data: d, encoding: .utf8) {
                        print(s)
                    }
                } else {
                    print(res.stdout)
                    if res.exitCode != 0 { fputs(res.stderr + "\n", stderr) }
                }
                return res.exitCode
            }
            if asJSON {
                let payload: [String: Any] = [
                    "ok": false,
                    "projectDir": projectDir.path,
                    "error": "Scripts/build-ios-testflight.sh not found"
                ]
                if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                   let s = String(data: d, encoding: .utf8) {
                    print(s)
                }
            } else {
                fputs("zerokit ios release: Scripts/build-ios-testflight.sh not found in \(projectDir.path). Open Package.swift in Xcode to archive & sign.\n", stderr)
            }
            return 1
        case "device":
            fputs("zerokit ios device: direct unsigned CLI device deployment is unsupported; open Package.swift in Xcode with your signing team to deploy to a physical iOS device.\n", stderr)
            return 2
        default:
            fputs("Unknown `zerokit ios` subcommand '\(sub)'. Expected: doctor | sim | test | release.\n", stderr)
            return 2
        }
    }

    private static func runIOSDoctor(projectDir: URL, asJSON: Bool) -> Int32 {
        var checks: [DoctorCheck] = []
        let simSDK = runShell("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
        checks.append(DoctorCheck(name: "ios_simulator_sdk", status: simSDK.code == 0 && !simSDK.out.isEmpty ? "PASS" : "FAIL", detail: simSDK.code == 0 ? simSDK.out : "Missing iphonesimulator SDK"))

        let devSDK = runShell("/usr/bin/xcrun", ["--sdk", "iphoneos", "--show-sdk-path"])
        checks.append(DoctorCheck(name: "ios_device_sdk", status: devSDK.code == 0 && !devSDK.out.isEmpty ? "PASS" : "WARN", detail: devSDK.code == 0 ? devSDK.out : "Missing iphoneos SDK"))

        let runtimes = runShell("/usr/bin/xcrun", ["simctl", "list", "runtimes", "iOS", "--json"])
        checks.append(DoctorCheck(name: "ios_simulator_runtimes", status: runtimes.code == 0 && runtimes.out.contains("iOS") ? "PASS" : "WARN", detail: runtimes.code == 0 ? "iOS Simulator runtime available" : runtimes.out))

        let booted = runShell("/usr/bin/xcrun", ["simctl", "list", "devices", "booted"])
        let hasBooted = booted.out.contains("(Booted)")
        checks.append(DoctorCheck(name: "booted_simulator", status: hasBooted ? "PASS" : "WARN", detail: hasBooted ? "Booted simulator detected" : "No simulator currently booted (run `xcrun simctl boot <UDID>`)"))

        let devicectl = runShell("/usr/bin/xcrun", ["devicectl", "list", "devices"])
        checks.append(DoctorCheck(name: "devicectl", status: devicectl.code == 0 ? "PASS" : "WARN", detail: devicectl.code == 0 ? "devicectl available" : "devicectl unavailable"))

        if let manifestURL = ZeroKitManifest.findManifestURL(startingAt: projectDir),
           let manifest = ZeroKitManifest.load(from: manifestURL) {
            checks.append(DoctorCheck(name: "project_manifest", status: "PASS", detail: "app=\(manifest.appName), platform=\(manifest.platform), minIOS=\(manifest.minIOS ?? "17.0")"))
        }

        let hasFail = checks.contains { $0.status == "FAIL" }
        if asJSON {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(checks), let s = String(data: data, encoding: .utf8) { print(s) }
        } else {
            print("ZeroKit iOS Doctor:")
            for c in checks { print("  [\(c.status)] \(c.name): \(c.detail)") }
        }
        return hasFail ? 1 : 0
    }

    internal static func runIOSSim(projectDir: URL, noLaunch: Bool, asJSON: Bool, silent: Bool = false) -> Int32 {
        // 1. Inside ZeroKit repo itself, delegate cleanly to Scripts/build-ios-sim.sh.
        let repoSimScript = projectDir.appendingPathComponent("Scripts/build-ios-sim.sh")
        if FileManager.default.fileExists(atPath: repoSimScript.path) {
            var scriptArgs = [repoSimScript.path]
            if noLaunch { scriptArgs.append("--no-launch") }
            let res = runShell("/bin/bash", scriptArgs, cwd: projectDir)
            if !silent {
                if asJSON {
                    let payload: [String: Any] = ["ok": res.exitCode == 0, "projectDir": projectDir.path, "tail": String((res.stdout + "\n" + res.stderr).suffix(1200))]
                    if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), let s = String(data: d, encoding: .utf8) { print(s) }
                } else {
                    print(res.stdout)
                    if res.exitCode != 0 { fputs(res.stderr + "\n", stderr) }
                }
            }
            return res.exitCode
        }

        // 2. Downstream scaffolded ZeroKit iOS package: compile with xcodebuild for iOS Simulator.
        // Note: Single-product SwiftPM packages (`--platform ios`) expose one scheme named `<AppName>`,
        // whereas multi-product packages (`--platform both`) expose `<AppName>IOS`.
        let manifest = ZeroKitManifest.findManifestURL(startingAt: projectDir).flatMap { ZeroKitManifest.load(from: $0) }
        let appName = manifest?.appName ?? projectDir.lastPathComponent
        let scheme = (manifest?.platform == "ios") ? appName : "\(appName)IOS"
        let buildRes = runShell(
            "/usr/bin/xcodebuild",
            ["-scheme", scheme, "-destination", "generic/platform=iOS Simulator", "CODE_SIGNING_ALLOWED=NO", "build"],
            cwd: projectDir
        )
        if !silent {
            if asJSON {
                let payload: [String: Any] = [
                    "ok": buildRes.exitCode == 0,
                    "scheme": scheme,
                    "projectDir": projectDir.path,
                    "tail": String((buildRes.stdout + "\n" + buildRes.stderr).suffix(1200))
                ]
                if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), let s = String(data: d, encoding: .utf8) { print(s) }
            } else {
                if buildRes.exitCode == 0 {
                    print("Built iOS Simulator scheme '\(scheme)' in \(projectDir.path)")
                } else {
                    fputs("xcodebuild iOS Simulator build failed:\n\(buildRes.stderr)\n\(buildRes.stdout)\n", stderr)
                }
            }
        }
        return buildRes.exitCode
    }

    private static func runIOSTest(projectDir: URL, asJSON: Bool) -> Int32 {
        let sdkRes = runShell("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
        guard sdkRes.code == 0, !sdkRes.out.isEmpty else {
            fputs("zerokit ios test: iphonesimulator SDK not installed.\n", stderr)
            return 1
        }
        let manifest = ZeroKitManifest.findManifestURL(startingAt: projectDir).flatMap { ZeroKitManifest.load(from: $0) }
        let scheme: String
        if let manifest {
            scheme = (manifest.platform == "ios") ? manifest.appName : "\(manifest.appName)IOS"
        } else {
            scheme = "ZeroKitIOSTests"
        }
        // Pick booted simulator or first available iPhone simulator.
        let bootedRes = runShell("/usr/bin/xcrun", ["simctl", "list", "devices", "available", "--json"])
        var simName = "iPhone 16"
        if let data = bootedRes.out.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let devices = root["devices"] as? [String: [[String: Any]]] {
            let all = devices.values.flatMap { $0 }.filter { ($0["isAvailable"] as? Bool) == true && (($0["name"] as? String)?.contains("iPhone") == true) }
            if let booted = all.first(where: { ($0["state"] as? String) == "Booted" }), let udid = booted["udid"] as? String {
                simName = udid
            } else if let first = all.first, let udid = first["udid"] as? String {
                simName = udid
            }
        }
        let destination = simName.contains("-") ? "platform=iOS Simulator,id=\(simName)" : "platform=iOS Simulator,name=\(simName)"
        let testRes = runShell(
            "/usr/bin/xcodebuild",
            ["test", "-scheme", scheme, "-destination", destination, "CODE_SIGNING_ALLOWED=NO"],
            cwd: projectDir
        )
        if asJSON {
            let payload: [String: Any] = [
                "ok": testRes.exitCode == 0,
                "scheme": scheme,
                "destination": destination,
                "tail": String((testRes.stdout + "\n" + testRes.stderr).suffix(1200))
            ]
            if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]), let s = String(data: d, encoding: .utf8) { print(s) }
        } else {
            print(testRes.stdout.suffix(2000))
            if testRes.exitCode != 0 { fputs(testRes.stderr + "\n", stderr) }
        }
        return testRes.exitCode
    }

    private struct ProductBundleMatcher {
        let exactLocalStems: Set<String>
        let externalPackagePrefixes: Set<String>

        func matches(bundleStem: String) -> Bool {
            if exactLocalStems.contains(bundleStem) { return true }
            return externalPackagePrefixes.contains { pkg in
                bundleStem == pkg || bundleStem.hasPrefix("\(pkg)_")
            }
        }
    }

    /// Resolves exact `<PackageName>_<TargetName>` bundle stems for the selected product's local
    /// target graph AND all transitive external package names via `swift package show-dependencies`.
    private static func resolveProductBundleMatcher(projectDir: URL, productName: String) -> ProductBundleMatcher {
        var exactLocal: Set<String> = [productName]
        var externalPkgs: Set<String> = []

        let dumpRes = runShell("/usr/bin/env", ["swift", "package", "dump-package"], cwd: projectDir)
        var directExternalPkgs: Set<String> = []
        var unresolvedExternalByName: Set<String> = []
        if dumpRes.exitCode == 0,
           let data = dumpRes.stdout.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let pkgName = (root["name"] as? String) ?? ""
            var targetLocalDeps: [String: [String]] = [:]
            var targetByNameDeps: [String: [String]] = [:]
            var targetPkgDeps: [String: [String]] = [:]
            if let targets = root["targets"] as? [[String: Any]] {
                for t in targets {
                    guard let tName = t["name"] as? String else { continue }
                    var localDeps: [String] = []
                    var byNameList: [String] = []
                    var extPkgs: [String] = []
                    if let deps = t["dependencies"] as? [[String: Any]] {
                        for d in deps {
                            if let byName = d["byName"] as? [Any], let first = byName.first as? String {
                                byNameList.append(first)
                            } else if let target = d["target"] as? [Any], let first = target.first as? String {
                                localDeps.append(first)
                            } else if let prod = d["product"] as? [Any] {
                                if prod.count >= 2, let pkg = prod[1] as? String {
                                    extPkgs.append(pkg)
                                } else if let first = prod.first as? String {
                                    byNameList.append(first)
                                }
                            }
                        }
                    }
                    targetLocalDeps[tName] = localDeps
                    targetByNameDeps[tName] = byNameList
                    targetPkgDeps[tName] = extPkgs
                }
            }
            let localTargetNames = Set(targetLocalDeps.keys)
            var queue: [String] = []
            if let products = root["products"] as? [[String: Any]],
               let match = products.first(where: { ($0["name"] as? String) == productName }),
               let pTargets = match["targets"] as? [String] {
                queue.append(contentsOf: pTargets)
            } else {
                queue.append(productName)
            }
            var visited: Set<String> = []
            while let cur = queue.popLast() {
                guard visited.insert(cur).inserted else { continue }
                exactLocal.insert(cur)
                if !pkgName.isEmpty {
                    exactLocal.insert("\(pkgName)_\(cur)")
                }
                for dep in targetLocalDeps[cur] ?? [] {
                    if !visited.contains(dep) { queue.append(dep) }
                }
                for dep in targetByNameDeps[cur] ?? [] {
                    if localTargetNames.contains(dep) {
                        if !visited.contains(dep) { queue.append(dep) }
                    } else {
                        // External product referenced via `.byName`: may live in any external package.
                        unresolvedExternalByName.insert(dep)
                        externalPkgs.insert(dep)
                    }
                }
                for extPkg in targetPkgDeps[cur] ?? [] {
                    directExternalPkgs.insert(extPkg)
                    externalPkgs.insert(extPkg)
                }
            }
        }

        // Walk transitive external package dependencies via `swift package show-dependencies --format json`.
        let depsRes = runShell("/usr/bin/env", ["swift", "package", "show-dependencies", "--format", "json"], cwd: projectDir)
        if depsRes.exitCode == 0,
           let data = depsRes.stdout.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let topDeps = root["dependencies"] as? [[String: Any]] {
            func collectTransitive(_ node: [String: Any]) {
                if let name = node["name"] as? String, !name.isEmpty { externalPkgs.insert(name) }
                if let id = node["identity"] as? String, !id.isEmpty { externalPkgs.insert(id) }
                if let children = node["dependencies"] as? [[String: Any]] {
                    for c in children { collectTransitive(c) }
                }
            }
            for dep in topDeps {
                let name = (dep["name"] as? String) ?? ""
                let identity = (dep["identity"] as? String) ?? ""
                if directExternalPkgs.isEmpty
                    || !unresolvedExternalByName.isEmpty
                    || directExternalPkgs.contains(name)
                    || directExternalPkgs.contains(identity) {
                    collectTransitive(dep)
                }
            }
        }

        return ProductBundleMatcher(exactLocalStems: exactLocal, externalPackagePrefixes: externalPkgs)
    }

    private static func isSafeSinglePathComponent(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        for scalar in name.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
            if scalar == "/" || scalar == "\\" { return false }
        }
        return true
    }
}
