#if os(iOS)
    import UIKit
    import XCTest

    extension XCUIApplication {
        var sidebarToggle: XCUIElement {
            buttons.matching(NSPredicate(format: "label IN %@", ["Show sidebar", "Hide sidebar", "Toggle Sidebar"])).firstMatch
        }

        func openMoreIndex() -> Bool {
            let tab = tabBars.buttons["More"]
            guard tab.waitForExistence(timeout: 5), tab.isHittable else { return false }
            tab.tap()
            let index = navigationBars["More"]
            let back = navigationBars.buttons["BackButton"].firstMatch
            // Returning to the tab can reveal an existing section several pushes deep.
            for _ in 0 ..< 12 {
                if index.waitForExistence(timeout: 1) {
                    return true
                }
                guard back.isHittable else { return false }
                back.tap()
            }
            return index.exists
        }
    }

    /// Repeatable visual walkthrough of the real demo server, shared by baseline and redesign.
    /// Attachments stay in the external result bundle; no captured pixels belong in source.
    /// Reuse an available generic simulator with the demo account. Optional-category captures
    /// change navigation preferences, which the comparison workflow backs up and restores.
    @MainActor
    final class GusDesignCaptureUITests: XCTestCase {
        private var media: [[String: String]] = []
        private var demoToken = ""

        override func setUp() async throws {
            continueAfterFailure = false
            executionTimeAllowance = 600
            XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
            var request = URLRequest(url: URL(string: "http://127.0.0.1:8096/Users/AuthenticateByName")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let device = UIDevice.current.identifierForVendor?.uuidString ?? "simulator"
            request.setValue("MediaBrowser Client=\"GusDesignReview\", Device=\"XCTest\", DeviceId=\"gus-design-review-\(device)\", Version=\"1\"", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["Username": "gus", "Pw": "playa-demo"])
            let (data, _) = try await URLSession.shared.data(for: request)
            let auth = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let token = try XCTUnwrap(auth["AccessToken"] as? String)
            demoToken = token
            let user = try XCTUnwrap(auth["User"] as? [String: Any])
            let id = try XCTUnwrap(user["Id"] as? String)
            request = URLRequest(url: URL(string: "http://127.0.0.1:8096/Users/\(id)/Items?Recursive=true&Limit=1000")!)
            request.setValue(token, forHTTPHeaderField: "X-Emby-Token")
            let (items, _) = try await URLSession.shared.data(for: request)
            let result = try XCTUnwrap(JSONSerialization.jsonObject(with: items) as? [String: Any])
            media = (result["Items"] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["Id"] as? String, let name = item["Name"] as? String, let type = item["Type"] as? String else { return nil }
                return ["id": id, "name": name, "type": type]
            }
        }

        override nonisolated func tearDown() async throws {
            await MainActor.run {
                XCUIApplication().terminate()
                XCUIDevice.shared.orientation = .portrait
            }
            try await super.tearDown()
        }

        func testMoreUsesNativeBackThroughSettings() throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact iPhone tabs") }
            let app = launch("home", keywordOnly: true)
            let more = app.tabBars.buttons["More"]
            XCTAssertTrue(more.waitForExistence(timeout: 30))
            XCTAssertTrue(more.isHittable)
            more.tap()
            XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 8), app.debugDescription)
            let settings = app.buttons["Settings"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 8))
            settings.tap()
            let navigation = app.buttons["Navigation"].firstMatch
            for _ in 0 ..< 8 where !navigation.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(navigation.isHittable)
            navigation.tap()
            let childBack = app.navigationBars["Navigation"].buttons["BackButton"]
            XCTAssertTrue(childBack.waitForExistence(timeout: 8))
            childBack.tap()
            let sectionBack = app.navigationBars["Settings"].buttons["BackButton"]
            XCTAssertTrue(sectionBack.waitForExistence(timeout: 8))
            sectionBack.tap()
            XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 8))
            settings.tap()
            XCTAssertTrue(sectionBack.waitForExistence(timeout: 8))
            let leadingEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.55))
            let farEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.55))
            leadingEdge.press(forDuration: 0.05, thenDragTo: farEdge, withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 8), app.debugDescription)
        }

        func testMoreBackAndDisclosureInRightToLeftLayout() throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Requires compact iPhone tabs") }
            let app = XCUIApplication()
            app.launchArguments = [
                "--gus-demo-server",
                "--gus-disable-cloud-sync",
                "--gus-intelligence-test-unsupported",
                "--gus-route",
                "settings",
                "-AppleLanguages",
                "(ar)",
                "-AppleLocale",
                "ar_SA",
                "-AppleTextDirection",
                "YES",
                "-NSForceRightToLeftWritingDirection",
                "YES",
            ]
            app.launch()
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 30))
            XCTAssertGreaterThan(back.frame.midX, app.frame.midX)
            capture("settings-rtl-disclosure", waitsForLoading: false)
            back.tap()
            XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 8))
        }

        func testAccessibleIPadCanReopenSidebar() throws {
            guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad") }
            let app = launch("home", largeText: true, keywordOnly: true)
            let toggle = app.sidebarToggle
            XCTAssertTrue(toggle.waitForExistence(timeout: 30))
            let search = app.collectionViews["Sidebar"].staticTexts["Navigation.search"].firstMatch
            XCTAssertFalse(search.isHittable)
            toggle.tap()
            XCTAssertTrue(search.waitForExistence(timeout: 8))
            XCTAssertTrue(search.isHittable)
            search.tap()
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 8))
        }

        func testIPadR2SearchAndSidebar() throws {
            guard UIDevice.current.userInterfaceIdiom == .pad else {
                throw XCTSkip("Requires an iPad")
            }
            XCUIDevice.shared.orientation = .landscapeLeft
            let app = launch("home", keywordOnly: true)
            let hide = app.sidebarToggle
            XCTAssertTrue(hide.waitForExistence(timeout: 30))
            XCTAssertEqual(app.buttons.allElementsBoundByIndex.filter {
                $0.isHittable && $0.label.localizedCaseInsensitiveContains("sidebar")
            }.count, 1)
            XCTAssertFalse(app.searchFields.firstMatch.exists)
            hide.tap()
            XCTAssertTrue(app.descendants(matching: .any)["Navigation.section.home"].firstMatch.waitForNonExistence(timeout: 5))
            let show = app.sidebarToggle
            XCTAssertTrue(show.waitForExistence(timeout: 5))
            show.tap()
            let search = app.collectionViews["Sidebar"].staticTexts["Navigation.search"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText("Popeye")
            hide.tap()
            XCTAssertTrue(show.waitForExistence(timeout: 5))
            show.tap()
            XCTAssertEqual(field.value as? String, "Popeye")
            let mode = app.buttons["Search.displayMode"]
            XCTAssertTrue(mode.waitForExistence(timeout: 15))
            mode.tap()
            XCTAssertEqual(mode.label, "Grid")
            XCUIDevice.shared.orientation = .portrait
            XCTAssertEqual(field.value as? String, "Popeye")
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertEqual(field.value as? String, "Popeye")
        }

        func testIPadR2MainWindowNavigation() throws {
            guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad") }
            let album = try XCTUnwrap(media.first { $0["type"] == "MusicAlbum" })
            let app = try launch("item/" + XCTUnwrap(album["id"]))
            let title = try XCTUnwrap(album["name"])
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 30))
            XCTAssertTrue(app.sidebarToggle.exists)
            XCTAssertFalse(app.buttons["ContentLink.detailDone"].exists)
            let back = app.navigationBars[title].buttons["Home"]
            XCTAssertTrue(back.exists)
            back.tap()
            XCTAssertTrue(app.navigationBars["Home"].exists)
        }

        func testIPadR2ScopedLayoutsAndProfileDraft() throws {
            guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad") }
            let app = launch("home", keywordOnly: true, environment: ["GUS_DEMO_URL": "http://127.0.0.1:5062"])
            XCTAssertTrue(waitForRoot(app))
            XCTAssertTrue(openDestination("Music", app))
            let mode = app.buttons["Library.displayMode"]
            XCTAssertTrue(mode.waitForExistence(timeout: 15))
            XCTAssertEqual(mode.label, "List")
            mode.tap()
            XCTAssertEqual(mode.label, "Grid")
            XCTAssertTrue(openDestination("Home", app))
            XCTAssertTrue(openDestination("Music", app))
            XCTAssertEqual(mode.label, "Grid")
            XCTAssertTrue(openDestination("Photos", app))
            XCTAssertTrue(mode.waitForExistence(timeout: 15))
            XCTAssertEqual(mode.label, "List", "A different library keeps its own display choice")
            let albums = app.buttons["Albums"].firstMatch
            XCTAssertTrue(albums.waitForExistence(timeout: 10))
            albums.tap()
            XCTAssertTrue(albums.isSelected)
            XCTAssertTrue(openDestination("Home", app))
            XCTAssertTrue(openDestination("Photos", app))
            XCTAssertTrue(albums.isSelected)

            XCTAssertTrue(openDestination("Settings", app))
            let profile = app.buttons["Settings.profile"].firstMatch
            XCTAssertTrue(profile.waitForExistence(timeout: 15))
            profile.tap()
            let username = app.textFields["Username"]
            XCTAssertTrue(username.waitForExistence(timeout: 15))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: username)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
            let original = try XCTUnwrap(username.value as? String)
            username.tap()
            username.typeText(" draft")
            XCUIDevice.shared.orientation = .portrait
            XCTAssertEqual(username.value as? String, original + " draft")
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertEqual(username.value as? String, original + " draft")
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Profile"].waitForNonExistence(timeout: 10))
        }

        func testIPadR2SettingsScrollPositions() throws {
            guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires an iPad") }
            let app = launch("settings")
            XCTAssertTrue(waitForRoot(app))
            let theme = app.buttons["Settings.theme"]
            for _ in 0 ..< 8 where !theme.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(theme.isHittable)
            capture("settings-middle")
            let version = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Version")).firstMatch
            for _ in 0 ..< 8 where !version.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(version.isHittable)
            capture("settings-lower")
        }

        func testConnection() {
            let app = launch(nil)
            XCTAssertTrue(app.textFields["ConnectServerView.serverAddress"].waitForExistence(timeout: 15))
            capture("connect")
            let field = app.textFields["ConnectServerView.serverAddress"]
            field.tap()
            field.typeText("http://127.0.0.1:8096")
            capture("connect-keyboard")
            app.buttons["ConnectServerView.connectButton"].tap()
            XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 20))
            dismissKeyboard(app)
            capture("sign-in")
            if let options = button("More sign-in options", app) {
                options.tap()
                capture("sign-in-options")
            }
            let quick = app.buttons["Use Quick Connect"].firstMatch
            XCTAssertTrue(quick.waitForExistence(timeout: 15))
            if quick.isHittable {
                quick.tap()
                XCTAssertTrue(app.staticTexts["Authorization code"].waitForExistence(timeout: 15))
                capture("quick-connect")
            }
        }

        func testRootDestinations() {
            for (route, name) in [("home", "home"), ("libraries", "libraries"), ("downloaded", "downloads"), ("settings", "settings")] {
                let app = launch(route)
                XCTAssertTrue(waitForRoot(app))
                capture(name)
                if route == "home", UIDevice.current.userInterfaceIdiom == .pad {
                    capture("more")
                }
                if route == "home", let show = button("NextUp.showAll", app) {
                    show.tap()
                    capture("next-up")
                }
                if route == "settings" {
                    if let profile = button("Settings.profile", app) {
                        profile.tap()
                        capture("profile")
                        dismissSheet(app)
                    }
                    app.swipeUp()
                    capture("settings-middle")
                    app.swipeUp()
                    capture("settings-lower")
                }
            }
        }

        func testThemeAndNextUpOptions() {
            let app = launch("settings")
            let theme = app.buttons["Settings.theme"]
            for _ in 0 ..< 8 where !theme.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(theme.waitForExistence(timeout: 10))
            theme.tap(); app.buttons["Apple default"].firstMatch.tap()
            capture("theme-apple")
            app.terminate(); app.launch()
            for _ in 0 ..< 8 where !theme.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(theme.label.contains("Apple default"))
            theme.tap(); app.buttons["Custom"].firstMatch.tap()
            capture("theme-custom")
            let picker = app.buttons["Settings.accentColor"]
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
            XCTAssertTrue(app.staticTexts["Colors"].waitForExistence(timeout: 5) || app.buttons["Sliders"].exists)
            capture("theme-color-picker")
            app.buttons["Sliders"].firstMatch.tap()
            capture("theme-color-picker-sliders")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "color-picker-slider-hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            let hex = app.textFields.matching(NSPredicate(format: "label CONTAINS[c] %@ OR value MATCHES[c] %@", "Hex", "[A-F0-9]{6}")).firstMatch
            XCTAssertTrue(hex.waitForExistence(timeout: 5))
            hex.tap()
            hex.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "C66000")
            XCTAssertEqual((hex.value as? String)?.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "# ")), "C66000")
            capture("theme-color-picker-sliders")
            app.terminate(); app.launch()
            for _ in 0 ..< 8 where !theme.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(theme.label.contains("Custom"))
            capture("theme-custom-picked")
            theme.tap()
            XCTAssertTrue(app.buttons["Gus Default"].firstMatch.waitForExistence(timeout: 5))
            app.buttons["Gus Default"].firstMatch.tap()
            capture("theme-gus")
            let home = launch("home")
            XCTAssertTrue(waitForRoot(home))
            if let show = button("NextUp.showAll", home) {
                show.tap()
                let layout = home.buttons["NextUp.displayMode"]
                XCTAssertTrue(layout.waitForExistence(timeout: 10))
                capture("next-up")
                layout.tap(); capture("next-up-grid")
                layout.tap()
            }
        }

        func testProfileCancelAndSave() async throws {
            // Let failures unwind this async test before XCTest starts clean-up.
            continueAfterFailure = true
            let testName = "gus-profile-" + UUID().uuidString.prefix(8)
            let password = "profile-fixture"
            var create = try URLRequest(url: XCTUnwrap(URL(string: "http://127.0.0.1:8096/Users/New")))
            create.httpMethod = "POST"
            create.setValue(demoToken, forHTTPHeaderField: "X-Emby-Token")
            create.setValue("application/json", forHTTPHeaderField: "Content-Type")
            create.httpBody = try JSONSerialization.data(withJSONObject: ["Name": testName, "Password": password])
            let (data, _) = try await URLSession.shared.data(for: create)
            let user = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let id = try XCTUnwrap(user["Id"] as? String)
            let userURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8096/Users/" + id))
            var remove = URLRequest(url: userURL, timeoutInterval: 15)
            remove.httpMethod = "DELETE"
            remove.setValue(demoToken, forHTTPHeaderField: "X-Emby-Token")
            addTeardownBlock { @Sendable [remove] in
                let (_, response) = try await URLSession.shared.data(for: remove)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
            }

            let app = launch("settings", keywordOnly: true, environment: ["GUS_DEMO_USERNAME": testName, "GUS_DEMO_PASSWORD": password])
            let profile = app.buttons["Settings.profile"].firstMatch
            guard profile.waitForExistence(timeout: 30), profile.isHittable else {
                XCTFail("The account row must be available to open the profile.")
                return
            }
            profile.tap()
            let save = app.buttons["Profile.save"]
            let username = app.textFields["Username"]
            guard username.waitForExistence(timeout: 15) else {
                XCTFail("The profile editor must present its username field.")
                return
            }
            let populated = NSPredicate(format: "value == %@ AND enabled == true", testName)
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: populated, object: username)], timeout: 15)
            XCTAssertTrue(app.buttons["Profile.picture"].exists)
            XCTAssertTrue(app.secureTextFields["New password"].exists)
            XCTAssertTrue(app.secureTextFields["Confirm new password"].exists)
            XCTAssertFalse(save.exists && save.isEnabled)
            capture("profile")
            username.tap(); username.typeText(" discard")
            XCTAssertFalse(save.exists && save.isEnabled)
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Profile"].waitForNonExistence(timeout: 10))

            profile.tap()
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: populated, object: username)], timeout: 15)
            username.tap(); username.typeText(" updated")
            username.typeText("\n")
            let current = app.secureTextFields["Current password"]
            for _ in 0 ..< 6 where !current.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(current.isHittable)
            current.tap(); current.typeText(password)
            XCTAssertTrue(save.isEnabled)
            save.tap()
            XCTAssertTrue(app.navigationBars["Profile"].waitForNonExistence(timeout: 20))
            profile.tap()
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", testName + " updated"), object: username)], timeout: 15)
            XCTAssertFalse(save.exists && save.isEnabled)
        }

        func testLibraryCategories() {
            for (title, name) in [("Movies", "movies"), ("Shows", "shows"), ("Music", "music"), ("Books", "books"), ("Photos", "photos"), ("Live TV", "live-tv"), ("Discover", "discover"), ("Playlists", "playlists")] {
                let app = launch("home")
                XCTAssertTrue(waitForRoot(app))
                guard openDestination(title, app) else { continue }
                capture(name)
                if name == "movies", let filter = button("Sort and Filter", app) ?? button("Filter", app) {
                    filter.tap()
                    capture("movies-filter")
                }
                if name == "playlists", let create = button("Playlist.create", app) {
                    create.tap()
                    capture("playlist-new")
                }
                if name == "discover", let connect = button("Seerr.connect", app) ?? button("Connect Seerr", app) ?? button("Connect", app) {
                    connect.tap()
                    capture("seerr-connect")
                }
            }
        }

        func testDetails() {
            for (type, name) in [("Movie", "movie"), ("Series", "series"), ("Episode", "episode"), ("MusicArtist", "artist"), ("MusicAlbum", "album"), ("Book", "book"), ("Playlist", "playlist"), ("BoxSet", "collection")] {
                guard let item = media.first(where: { $0["type"] == type }), let id = item["id"] else { continue }
                let app = launch("item/" + id)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    XCTAssertTrue(app.navigationBars[item["name"] ?? ""].waitForExistence(timeout: 30))
                    XCTAssertFalse(app.buttons["ContentLink.detailDone"].exists)
                } else {
                    XCTAssertTrue(app.buttons["ContentLink.detailDone"].waitForExistence(timeout: 30))
                }
                capture(name + "-detail")
                if type == "Movie" || type == "Episode" {
                    app.swipeUp()
                    capture(name + "-lower")
                    app.swipeUp()
                    capture(name + "-about")
                }
                if type == "Movie", let actions = button("Detail.actions", app) {
                    actions.tap()
                    capture("movie-actions")
                    if let add = button("Add to playlist", app) {
                        add.tap()
                        capture("add-to-playlist")
                    }
                }
                if type == "Playlist", let more = button("Playlist.more", app) ?? button("More", app) {
                    more.tap()
                    capture("playlist-detail-actions")
                }
            }
        }

        func testRecentSearchesReplayRemoveAndClear() {
            continueAfterFailure = false
            let app = launch("search", keywordOnly: true, environment: ["GUS_DEMO_URL": "http://127.0.0.1:5061"])
            defer { app.terminate() }
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 30))
            let clear = app.buttons["Search.clearRecent"].firstMatch
            func clearAll() {
                clear.tap()
                let confirm = app.alerts.buttons["Clear search history"].firstMatch
                XCTAssertTrue(confirm.waitForExistence(timeout: 5))
                confirm.tap()
            }
            if clear.exists {
                clearAll()
            }

            let id = "47000000000000000000000000000001"
            let result = app.buttons["Search.genre." + id].firstMatch
            field.tap()
            field.typeText("Hor")
            XCTAssertTrue(result.waitForExistence(timeout: 15))
            field.typeText("ror")
            XCTAssertEqual(field.value as? String, "Horror")
            dismissKeyboard(app)
            result.tap()
            XCTAssertTrue(app.navigationBars["Horror"].waitForExistence(timeout: 10))
            app.navigationBars["Horror"].buttons["BackButton"].tap()
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            XCTAssertEqual(field.value as? String, "Horror")
            let close = app.buttons["Search.clearResults"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 8))
            close.tap()

            let typed = app.buttons["Search.recent.typed:horror"].firstMatch
            let genre = app.buttons["Search.recent.related:genre:id:" + id].firstMatch
            XCTAssertTrue(typed.waitForExistence(timeout: 8))
            XCTAssertTrue(genre.exists)
            XCTAssertFalse(app.buttons["Search.recent.typed:hor"].exists)
            capture("recent-searches")
            app.terminate()
            app.launch()
            XCTAssertTrue(typed.waitForExistence(timeout: 30))
            typed.tap()
            XCTAssertTrue(result.waitForExistence(timeout: 15))
            XCTAssertTrue((field.exists && field.value as? String == "Horror") || app.navigationBars["Horror"].exists, app.debugDescription)
            close.tap()
            XCTAssertTrue(genre.waitForExistence(timeout: 8))
            genre.tap()
            let member = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The Lantern House")).firstMatch
            XCTAssertTrue(member.waitForExistence(timeout: 15))
            app.navigationBars["Horror"].buttons["BackButton"].tap()

            XCTAssertTrue(typed.waitForExistence(timeout: 8))
            typed.press(forDuration: 1.2)
            let remove = app.buttons["Remove from history"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            remove.tap()
            XCTAssertTrue(typed.waitForNonExistence(timeout: 5))
            XCTAssertTrue(genre.exists)
            clear.tap()
            XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 5))
            capture("clear-search-history", waitsForLoading: false)
            app.alerts.buttons["Cancel"].tap()
            XCTAssertTrue(genre.exists)
            clearAll()
            XCTAssertTrue(genre.waitForNonExistence(timeout: 5))
            app.terminate()
            app.launch()
            XCTAssertTrue(field.waitForExistence(timeout: 30))
            XCTAssertFalse(genre.exists || typed.exists || clear.exists)
        }

        func testDetailTagsAndCreditsPushRelatedResultsAndReturn() {
            let app = launch("item/47000000000000000000000000000002", keywordOnly: true, environment: ["GUS_DEMO_URL": "http://127.0.0.1:5061"])
            XCTAssertTrue(waitForMovieDetail(app))
            let idPrefix = "470000000000000000000000000000"
            let fields = [
                ("genre:id:" + idPrefix + "01", "Horror"),
                ("studio:name:beacon works", "Beacon Works"),
                ("person:id:" + idPrefix + "08:The Keeper", "Mara Lake"),
                ("person:id:" + idPrefix + "09:Director", "Rowan Vale"),
            ]
            for (id, name) in fields {
                let link = app.buttons["Detail.related." + id].firstMatch
                for _ in 0 ..< 8 {
                    if link.exists, link.isHittable, link.frame.midY < app.frame.maxY - 85 {
                        break
                    }
                    app.swipeUp(velocity: .slow)
                }
                XCTAssertTrue(link.isHittable, "Expected detail control for " + name)
                let sourceY = link.frame.midY
                if name == "Mara Lake" {
                    capture("detail-credits-and-tags", waitsForLoading: false)
                }
                link.tap()
                let back = app.navigationBars[name].buttons["BackButton"].firstMatch
                XCTAssertTrue(back.waitForExistence(timeout: 12), "Expected Search from " + name)
                XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 8))
                let movie = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The Lantern House")).firstMatch
                XCTAssertTrue(movie.waitForExistence(timeout: 10))
                XCTAssertFalse(app.keyboards.firstMatch.exists)
                if name == "Horror" {
                    movie.tap()
                    XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 12))
                    capture("pushed-movie-artwork", waitsForLoading: false)
                    app.navigationBars.buttons["BackButton"].firstMatch.tap()
                    XCTAssertTrue(back.waitForExistence(timeout: 8))
                    capture("related-horror-results")
                }
                back.tap()
                XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 10))
                XCTAssertEqual(link.frame.midY, sourceY, accuracy: 12, "Back should restore the position of " + name)
            }
            if UIDevice.current.userInterfaceIdiom == .phone {
                app.buttons["ContentLink.detailDone"].tap()
            }
            XCTAssertTrue(openDestination("Search", app))
            let recent = app.buttons["Search.recent.related:person:id:" + idPrefix + "09"]
            XCTAssertTrue(recent.waitForExistence(timeout: 8))
            XCTAssertTrue(recent.isHittable, app.debugDescription)
            recent.tap()
            XCTAssertTrue(app.navigationBars["Rowan Vale"].waitForExistence(timeout: 8))
            app.navigationBars["Rowan Vale"].buttons["BackButton"].tap()
            XCTAssertTrue(recent.waitForExistence(timeout: 8))
        }

        func testRecommendationsAppearBelowAbout() {
            let app = launch("item/47000000000000000000000000000002", environment: ["GUS_DEMO_URL": "http://127.0.0.1:5061"])
            XCTAssertTrue(waitForMovieDetail(app))
            let recommended = app.staticTexts["Recommended"].firstMatch
            for _ in 0 ..< 8 where !visible(recommended, in: app) {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(visible(recommended, in: app))
            let about = app.staticTexts["About"].firstMatch
            XCTAssertTrue(about.exists)
            XCTAssertFalse(app.staticTexts["Media"].exists, "An item without technical metadata should not reserve an empty card.")
            XCTAssertLessThan(about.frame.maxY, recommended.frame.minY)
            capture("recommendations-below-about", waitsForLoading: false)
        }

        func testSearchOriginDetailKeepsRelatedResultsAcrossTabs() {
            let app = launch("search", keywordOnly: true, environment: ["GUS_DEMO_URL": "http://127.0.0.1:5061"])
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 30))
            field.tap()
            field.typeText("Lantern\n")
            let movie = app.buttons["Search.result.47000000000000000000000000000002"].firstMatch
            XCTAssertTrue(movie.waitForExistence(timeout: 12))
            XCTAssertTrue(movie.isHittable, app.debugDescription)
            movie.tap()
            XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 10), app.debugDescription)
            let genre = app.buttons["Detail.related.genre:id:47000000000000000000000000000001"]
            for _ in 0 ..< 5 where !genre.isHittable {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(genre.isHittable)
            genre.tap()
            let related = app.navigationBars["Horror"]
            XCTAssertTrue(related.waitForExistence(timeout: 12))
            XCTAssertTrue(openDestination("Home", app))
            XCTAssertTrue(openDestination("Search", app))
            XCTAssertTrue(related.waitForExistence(timeout: 8))
            related.buttons["BackButton"].tap()
            XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 10))
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            XCTAssertTrue(movie.waitForExistence(timeout: 10))
            XCTAssertTrue((field.exists && field.value as? String == "Lantern") || app.navigationBars["Lantern"].exists, app.debugDescription)
            app.buttons["Search.clearResults"].tap()
            XCTAssertTrue(app.buttons["Search.recent.typed:lantern"].waitForExistence(timeout: 5))
        }

        func testRelatedGridRetainsScrolledMemberAcrossDetailAndTabs() {
            let app = launch("search", keywordOnly: true, environment: ["GUS_DEMO_URL": "http://127.0.0.1:5061"])
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 30))
            field.tap()
            field.typeText("Lantern\n")
            let source = app.buttons["Search.result.47000000000000000000000000000002"].firstMatch
            XCTAssertTrue(source.waitForExistence(timeout: 15))
            source.tap()
            XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 10))
            let genre = app.buttons["Detail.related.genre:name:coastal mystery"]
            XCTAssertTrue(genre.waitForExistence(timeout: 8), app.debugDescription)
            if !genre.isHittable {
                centerForTap(genre, in: app)
            }
            XCTAssertTrue(genre.isHittable)
            genre.tap()
            let grid = app.navigationBars["Coastal Mystery"]
            XCTAssertTrue(grid.waitForExistence(timeout: 12))
            let movies = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Midnight Story "))
            let first = movies.matching(NSPredicate(format: "label BEGINSWITH %@", "Midnight Story 01")).firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 12))
            let member = movies.matching(NSPredicate(format: "label BEGINSWITH %@", "Midnight Story 24")).firstMatch
            for _ in 0 ..< 16 where !visible(member, in: app) {
                app.swipeUp(velocity: .slow)
            }
            centerForTap(member, in: app)
            XCTAssertTrue(visible(member, in: app))
            XCTAssertFalse(visible(first, in: app))
            capture("related-coastal-scrolled", waitsForLoading: false)
            let y = member.frame.midY
            tapVisibleCenter(member, in: app)
            XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 12))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(grid.waitForExistence(timeout: 8))
            assertRestored(member, at: y, in: app)
            XCTAssertTrue(openDestination("Home", app))
            XCTAssertTrue(openDestination("Search", app))
            XCTAssertTrue(grid.waitForExistence(timeout: 8))
            assertRestored(member, at: y, in: app)
            XCTAssertFalse(visible(first, in: app))
        }

        private func visible(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
            guard element.exists else { return false }
            let frame = element.frame
            let viewport = app.frame.insetBy(dx: 0, dy: 90)
            guard !frame.isEmpty, viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
            let keyboard = app.keyboards.firstMatch
            return !keyboard.exists || frame.midY < keyboard.frame.minY - 60
        }

        private func centerForTap(_ element: XCUIElement, in app: XCUIApplication) {
            let bounds = app.frame
            let keyboard = app.keyboards.firstMatch
            let bottom = min(bounds.maxY - 100, keyboard.exists ? keyboard.frame.minY - 60 : bounds.maxY)
            let top = bounds.minY + 140
            let center = (top + bottom) / 2
            let height = bottom - top
            XCTAssertGreaterThan(height, 100)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            for _ in 0 ..< 8 {
                guard element.exists else { break }
                let distance = element.frame.midY - center
                if abs(distance) < height * 0.22 {
                    return
                }
                let drag = min(abs(distance), height * 0.65) * (distance > 0 ? 1 : -1)
                let x = bounds.width * 0.65
                let start = center + drag / 2 - bounds.minY
                origin.withOffset(CGVector(dx: x, dy: start)).press(
                    forDuration: 0.08, thenDragTo: origin.withOffset(CGVector(dx: x, dy: start - drag)),
                    withVelocity: .slow, thenHoldForDuration: 0.2
                )
            }
            XCTFail("Expected the measured control in the unobstructed center of the results")
        }

        /// An element tap may scroll a lazy grid after we measure it. A physical
        /// tap at the visible center leaves that measured viewport in place.
        private func tapVisibleCenter(_ element: XCUIElement, in app: XCUIApplication) {
            XCTAssertTrue(visible(element, in: app))
            let frame = element.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)).tap()
        }

        private func assertRestored(_ element: XCUIElement, at y: CGFloat, in app: XCUIApplication) {
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                self.visible(element, in: app) && abs(element.frame.midY - y) <= 8
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 6), .completed, "Expected row at \(y), found \(element.frame.midY)")
        }

        func testGenreSearchOpensMembersAndRestoresQuery() {
            let app = launch("search", keywordOnly: true, environment: ["GUS_DEMO_URL": "http://127.0.0.1:5061"])
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 30))
            field.tap()
            field.typeText("Horror")
            let result = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "Search.genre.")).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 20))
            XCTAssertTrue(result.label.contains("Horror"))
            capture("genre-horror-search-result")
            result.tap()
            let navigation = app.navigationBars["Horror"]
            XCTAssertTrue(navigation.waitForExistence(timeout: 12))
            XCTAssertFalse(app.buttons["Detail.play"].exists)
            XCTAssertTrue(app.buttons["Library.displayMode"].exists)
            let member = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The Lantern House")).firstMatch
            XCTAssertTrue(member.waitForExistence(timeout: 12))
            capture("genre-horror")
            navigation.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            XCTAssertEqual(field.value as? String, "Horror")
            XCTAssertTrue(result.exists)

            field.tap()
            let clear = app.buttons["Clear text"].firstMatch
            XCTAssertTrue(clear.waitForExistence(timeout: 5))
            clear.tap()
            field.tap()
            field.typeText("Midnight")
            dismissKeyboard(app)

            let movieResults = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Midnight Story "))
            let firstMovie = movieResults.matching(NSPredicate(format: "label BEGINSWITH %@", "Midnight Story 01")).firstMatch
            XCTAssertTrue(firstMovie.waitForExistence(timeout: 12))
            let deepGenre = app.descendants(matching: .any)["Search.genre.47000000000000000000000000000004"].firstMatch
            XCTAssertFalse(visible(deepGenre, in: app))
            for _ in 0 ..< 20 where !visible(deepGenre, in: app) {
                app.swipeUp(velocity: .slow)
            }
            centerForTap(deepGenre, in: app)
            XCTAssertTrue(visible(deepGenre, in: app))
            XCTAssertFalse(visible(firstMovie, in: app))
            let nearbyMovies = (43 ... 48).reversed().map { number in
                movieResults.matching(NSPredicate(format: "label BEGINSWITH %@", "Midnight Story \(number)")).firstMatch
            }
            guard let anchor = nearbyMovies.first(where: { visible($0, in: app) }) else {
                XCTFail("Expected a visible movie beside the scrolled genre")
                return
            }
            let anchorLabel = anchor.label
            capture("typed-midnight-scrolled", waitsForLoading: false)
            let originalY = anchor.frame.midY
            tapVisibleCenter(deepGenre, in: app)
            let midnight = app.navigationBars["Midnight Mysteries"]
            XCTAssertTrue(midnight.waitForExistence(timeout: 12))
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Night Radio")).firstMatch.waitForExistence(timeout: 8))
            midnight.buttons.element(boundBy: 0).tap()

            XCTAssertTrue(field.waitForExistence(timeout: 8))
            XCTAssertEqual(field.value as? String, "Midnight")
            let restored = movieResults.matching(NSPredicate(format: "label == %@", anchorLabel)).firstMatch
            XCTAssertTrue(restored.waitForExistence(timeout: 8))
            assertRestored(restored, at: originalY, in: app)
            XCTAssertFalse(visible(firstMovie, in: app))
            XCTAssertTrue(openDestination("Home", app))
            XCTAssertTrue(openDestination("Search", app))
            if field.exists {
                XCTAssertEqual(field.value as? String, "Midnight")
            } else {
                XCTAssertTrue(app.navigationBars["Midnight"].staticTexts["Midnight"].waitForExistence(timeout: 8))
            }
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            assertRestored(restored, at: originalY, in: app)
        }

        func testSynopsisRespondsToWidthAndAccessibilityText() throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Uses an iPhone portrait and landscape width") }
            XCUIDevice.shared.orientation = .portrait
            defer { XCUIDevice.shared.orientation = .portrait }
            let fixture = ["GUS_DEMO_URL": "http://127.0.0.1:5060"]
            let long = launch("item/46000000000000000000000000000001", environment: fixture)
            let preview = long.staticTexts["Detail.heroOverview"]
            let more = long.buttons["Detail.fullSynopsis"]
            XCTAssertTrue(preview.waitForExistence(timeout: 20))
            XCTAssertTrue(more.waitForExistence(timeout: 5))
            let synopsis = preview.label
            more.tap()
            XCTAssertTrue(long.staticTexts["Synopsis.body"].waitForExistence(timeout: 5))
            XCTAssertEqual(long.staticTexts["Synopsis.body"].label, synopsis)
            long.buttons["Synopsis.done"].tap()
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(more.waitForNonExistence(timeout: 8))
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            let shortRoute = "item/46000000000000000000000000000002"
            let short = launch(shortRoute, environment: fixture)
            XCTAssertTrue(short.staticTexts["Detail.heroOverview"].waitForExistence(timeout: 20))
            XCTAssertFalse(short.buttons["Detail.fullSynopsis"].exists)
            let enlarged = launch(shortRoute, largeText: true, environment: fixture)
            XCTAssertTrue(enlarged.staticTexts["Detail.heroOverview"].waitForExistence(timeout: 20))
            XCTAssertTrue(enlarged.buttons["Detail.fullSynopsis"].waitForExistence(timeout: 8))
        }

        func testArtworkDetailsInBothAppearances() throws {
            for (type, name) in [("Movie", "movie"), ("Book", "book"), ("MusicAlbum", "album")] {
                let item = try XCTUnwrap(media.first { $0["type"] == type })
                let id = try XCTUnwrap(item["id"])
                for appearance in ["light", "dark"] {
                    let app = launch("item/" + id, appearance: appearance)
                    let detail = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", item["name"] ?? "")).firstMatch
                    XCTAssertTrue(detail.waitForExistence(timeout: 25))
                    capture(name + "-detail-" + appearance)
                }
            }
        }

        func testSearchAndNavigation() {
            let app = launch("search")
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 30))
            capture("search-entry")
            let field = app.searchFields.firstMatch
            field.tap()
            field.typeText("Sneeze")
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sneeze")).firstMatch.waitForExistence(timeout: 20))
            dismissKeyboard(app)
            capture("search-results")
            field.tap()
            if let clear = button("Clear text", app) {
                clear.tap()
            }
            // A new query explicitly focuses the native field after clearing.
            field.tap()
            field.typeText("zzzz-no-match-98765")
            dismissKeyboard(app)
            XCTAssertTrue(app.staticTexts["No results"].waitForExistence(timeout: 20))
            capture("search-empty")

            let settings = launch("settings")
            XCTAssertTrue(waitForRoot(settings))
            for _ in 0 ..< 3 {
                if let nav = button("Navigation", settings), nav.isHittable {
                    nav.tap()
                    capture("navigation")
                    if let edit = button("Edit", settings) {
                        edit.tap()
                        capture("navigation-edit")
                    }
                    break
                }
                settings.swipeUp()
            }
        }

        func testAudioAndBook() {
            if let item = media.first(where: { $0["type"] == "Audio" && !($0["name"] ?? "").hasPrefix("Repeat QA") }), let id = item["id"] {
                let app = launch("play/" + id)
                XCTAssertTrue(app.buttons[UIDevice.current.userInterfaceIdiom == .pad ? "AudioPlayer.close" : "Close"].waitForExistence(timeout: 30))
                if let pause = button("Pause", app) {
                    pause.tap()
                }
                capture("audio-player")
                let queue = app.buttons["Queue"].firstMatch
                if queue.waitForExistence(timeout: 5) {
                    let previous = app.buttons["Previous track"].firstMatch
                    if UIDevice.current.userInterfaceIdiom != .pad {
                        XCTAssertEqual(queue.frame.midY, previous.frame.midY, accuracy: 2)
                        XCTAssertGreaterThan(queue.frame.midY, app.frame.height * 0.65)
                    }
                    queue.tap()
                    XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
                    capture("audio-queue")
                    app.buttons["Close"].firstMatch.tap()
                }
                let close = app.buttons["AudioPlayer.close"]
                if close.isHittable {
                    close.tap()
                }
                capture("audio-accessory")
            }
            if let item = media.first(where: { $0["type"] == "Book" && $0["name"] == "Dracula" }), let id = item["id"] {
                let app = launch("item/" + id)
                if let read = button("Read", app), read.waitForExistence(timeout: 30) {
                    read.tap()
                    capture("book-reader")
                    if let chapters = button("Chapters", app) {
                        chapters.tap()
                        capture("book-chapters")
                    }
                }
            }
        }

        func testNextUpLibraryListReview() throws {
            for item in media.filter({ ["Movie", "Episode"].contains($0["type"] ?? "") }).prefix(6) {
                let app = try launch("item/" + XCTUnwrap(item["id"]))
                let action = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Add to Next Up", "Remove from Next Up")).firstMatch
                XCTAssertTrue(action.waitForExistence(timeout: 30))
                if action.label == "Add to Next Up" {
                    action.tap()
                }
            }
            let app = launch("home")
            let showAll = app.buttons["NextUp.showAll"].firstMatch
            XCTAssertTrue(showAll.waitForExistence(timeout: 30)); showAll.tap()
            let layout = app.buttons["NextUp.displayMode"]
            XCTAssertTrue(layout.waitForExistence(timeout: 10))
            if layout.label.contains("List") {
                layout.tap()
            }
            XCTAssertFalse(app.staticTexts["Saved"].exists)
            XCTAssertFalse(app.staticTexts["Resume · Saved"].exists)
            capture("next-up-library-list")
            layout.tap()
            XCTAssertTrue(layout.label.contains("List"))
            capture("next-up-library-grid")
            layout.tap()
            XCTAssertTrue(layout.label.contains("Grid"))
        }

        func testReviewFollowUp() throws {
            // Enrich only the synthetic demo account, through the same public UI as a user.
            let candidates = Array(media.filter { ["Movie", "Episode"].contains($0["type"] ?? "") }.prefix(6))
            XCTAssertGreaterThanOrEqual(candidates.count, 4)
            for item in candidates {
                let app = try launch("item/" + XCTUnwrap(item["id"]))
                let action = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Add to Next Up", "Remove from Next Up")).firstMatch
                XCTAssertTrue(action.waitForExistence(timeout: 30))
                if action.label == "Add to Next Up" {
                    action.tap()
                }
            }
            let app = launch("home")
            let showAll = app.buttons["NextUp.showAll"].firstMatch
            XCTAssertTrue(showAll.waitForExistence(timeout: 30)); showAll.tap()
            let layout = app.buttons["NextUp.displayMode"]
            XCTAssertTrue(layout.waitForExistence(timeout: 10))
            if layout.label.contains("List") {
                layout.tap()
            }
            capture("next-up")
            XCTAssertTrue(openDestination("Playlists", launch("home")))
            capture("playlists")
            capture("playlist-actions")
            let create = app.buttons["Playlist.create"]
            XCTAssertTrue(create.waitForExistence(timeout: 10))
            XCTAssertLessThan(create.frame.width, 64)
            create.tap()
            XCTAssertTrue(app.textFields["Name"].waitForExistence(timeout: 5))
            capture("playlist-new")
            app.buttons["Cancel"].firstMatch.tap()
            let playlist = try XCTUnwrap(media.first { $0["type"] == "Playlist" })
            let row = try app.staticTexts[XCTUnwrap(playlist["name"])].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
            XCTAssertTrue(app.buttons["Playlist.more"].waitForExistence(timeout: 10))
            capture("ordered-native-playlist")
            app.buttons["Playlist.more"].tap(); app.buttons["Edit"].tap()
            XCTAssertTrue(app.buttons["MediaListEditor.save"].waitForExistence(timeout: 5))
            capture("playlist-edit")
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Playlist.addItems"].exists)
        }

        private func openDownloadManager(_ app: XCUIApplication) {
            let options = app.buttons["Downloads.options"].firstMatch
            XCTAssertTrue(options.waitForExistence(timeout: 10))
            options.tap()
            let manage = app.buttons["Manage downloads"].firstMatch
            XCTAssertTrue(manage.waitForExistence(timeout: 5))
            manage.tap()
        }

        func testSettingsMenusAndDownloads() {
            let app = launch("settings")
            XCTAssertTrue(app.buttons["Settings.profile"].waitForExistence(timeout: 30))
            for (prefix, name) in [("Streaming quality", "settings-quality"), ("Appearance", "settings-appearance"), ("Limit content ratings", "settings-rating")] {
                for _ in 0 ..< 6 {
                    let target = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
                    if target.exists, target.isHittable {
                        target.tap()
                        capture(name)
                        app.tap()
                        break
                    }
                    app.swipeUp()
                }
            }
            let downloads = launch("downloaded")
            XCTAssertTrue(waitForRoot(downloads))
            openDownloadManager(downloads)
            capture("downloads-manager")
        }

        func testPhotoAndBookViewer() throws {
            let photo = try XCTUnwrap(media.first { $0["type"] == "Photo" })
            let photoID = try XCTUnwrap(photo["id"])
            let title = try XCTUnwrap(photo["name"])
            let gallery = launch("settings", keywordOnly: true)
            let settings = gallery.navigationBars["Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 30))
            try gallery.open(XCTUnwrap(URL(string: "gus://play/" + photoID)))
            let viewer = gallery.navigationBars[title]
            let close = viewer.buttons["Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 20))
            XCTAssertTrue(viewer.buttons["Play slideshow"].exists)
            capture("photo-viewer")
            close.tap()
            XCTAssertTrue(viewer.waitForNonExistence(timeout: 10))
            XCTAssertTrue(settings.isHittable)

            if let album = media.first(where: { $0["type"] == "PhotoAlbum" }), let id = album["id"] {
                let app = launch("item/" + id, keywordOnly: true)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 30))
                } else {
                    XCTAssertTrue(app.buttons["ContentLink.detailDone"].waitForExistence(timeout: 30))
                }
                capture("photo-album")
            }
            if let item = media.first(where: { $0["name"] == "Dracula" }), let id = item["id"] {
                let app = launch("item/" + id, keywordOnly: true)
                let read = app.buttons.matching(NSPredicate(format: "label IN %@", ["Read", "Continue reading"])).firstMatch
                if read.waitForExistence(timeout: 30) {
                    read.tap()
                    XCTAssertTrue(app.buttons["BookReader.done"].waitForExistence(timeout: 30))
                    capture("book-reader")
                    let chapters = app.buttons["Chapters"].firstMatch
                    if chapters.waitForExistence(timeout: 10) {
                        chapters.tap()
                        capture("book-chapters")
                    }
                }
            }
        }

        func testLibraryDisplayModes() throws {
            let libraries = launch("libraries")
            XCTAssertTrue(waitForRoot(libraries))
            let musicLibrary = libraries.buttons["Music"].firstMatch
            XCTAssertTrue(musicLibrary.waitForExistence(timeout: 30))
            let libraryMode = try XCTUnwrap(button("Libraries.displayMode", libraries))
            libraryMode.tap()
            XCTAssertTrue(musicLibrary.waitForExistence(timeout: 10))
            XCTAssertFalse(libraries.staticTexts["Something went wrong"].exists)
            capture("libraries-grid")

            let movies = launch("home")
            XCTAssertTrue(waitForRoot(movies))
            XCTAssertTrue(movies.staticTexts["Recently added movies"].firstMatch.waitForExistence(timeout: 30))
            XCTAssertFalse(movies.staticTexts["Some content could not be refreshed"].exists)
            XCTAssertTrue(openDestination("Movies", movies))
            let collectionsLink = movies.buttons["Library.collections"]
            XCTAssertTrue(collectionsLink.waitForExistence(timeout: 10))
            let mode = try XCTUnwrap(button("Library.displayMode", movies))
            mode.tap()
            capture("movies-list")
            mode.tap()
            capture("movies-grid")
            XCTAssertTrue(collectionsLink.isHittable)
        }

        func testMusicDisplayModes() {
            let app = launch("home")
            XCTAssertTrue(waitForRoot(app))
            XCTAssertTrue(openDestination("Music", app))
            capture("music")
            if let mode = button("Library.displayMode", app) {
                XCTAssertTrue(app.staticTexts["Artists"].waitForExistence(timeout: 15))
                mode.tap()
                capture("music-list")
            }
        }

        func testPushedMediaAndCollectionScreens() {
            let app = launch("home")
            XCTAssertTrue(waitForRoot(app))
            if openDestination("Movies", app), let movie = media.first(where: { $0["type"] == "Movie" }), let name = movie["name"] {
                let row = app.buttons[name].firstMatch
                if row.waitForExistence(timeout: 20) {
                    row.tap()
                    XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 20))
                    capture("movie-pushed")
                }
            }
            let playlists = launch("home")
            XCTAssertTrue(waitForRoot(playlists))
            if openDestination("Playlists", playlists), let playlist = media.first(where: { $0["type"] == "Playlist" }), let name = playlist["name"] {
                let row = playlists.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
                if row.waitForExistence(timeout: 20) {
                    row.press(forDuration: 1)
                    capture("playlist-actions")
                    playlists.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)).tap()
                    row.tap()
                    capture("playlist-pushed")
                    if let more = button("Playlist.more", playlists) {
                        more.tap()
                        if let edit = button("Edit", playlists) {
                            edit.tap()
                            capture("playlist-edit")
                            if let done = button("Cancel", playlists) {
                                done.tap()
                            }
                        }
                    }
                }
            }
            let collections = launch("home")
            XCTAssertTrue(waitForRoot(collections))
            if openDestination("Collections", collections) {
                capture("collections-grid")
                if let collection = media.first(where: { $0["type"] == "BoxSet" }), let name = collection["name"] {
                    let row = collections.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
                    if row.waitForExistence(timeout: 10) {
                        row.tap(); capture("collection-pushed")
                    }
                }
            }
        }

        func testDownloadManagementStates() throws {
            let item = try XCTUnwrap(media.first { $0["type"] == "Movie" && ($0["name"] ?? "").contains("May Irwin") })
            let id = try XCTUnwrap(item["id"])
            let title = try XCTUnwrap(item["name"])
            let app = launch("item/" + id, keywordOnly: true)
            XCTAssertTrue(waitForMovieDetail(app))
            let download = app.buttons["Download"].firstMatch
            let createdHere = download.waitForExistence(timeout: 5)
            if createdHere {
                download.tap()
                capture("download-in-progress", waitsForLoading: false)
            }
            let state = app.buttons["Detail.download"].firstMatch
            XCTAssertTrue(state.waitForExistence(timeout: 10))
            if !app.buttons["Downloaded"].firstMatch.waitForExistence(timeout: 30) {
                capture("download-in-progress", waitsForLoading: false)
            }
            let downloaded = launch("downloaded", keywordOnly: true)
            XCTAssertTrue(waitForRoot(downloaded))
            capture("downloads-populated")
            let videoRows = downloaded.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title))
            let visibleRow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                videoRows.allElementsBoundByAccessibilityElement.contains(where: \.isHittable)
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [visibleRow], timeout: 45), .completed, downloaded.debugDescription)
            let videoRow = try XCTUnwrap(videoRows.allElementsBoundByAccessibilityElement.first(where: \.isHittable))
            videoRow.tap()
            let video = downloaded.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Video")).firstMatch
            let nativeClose = downloaded.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Done"])).firstMatch
            XCTAssertTrue(video.waitForExistence(timeout: 25), downloaded.debugDescription)
            if !nativeClose.isHittable {
                downloaded.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)).tap()
            }
            XCTAssertTrue(nativeClose.isHittable, downloaded.debugDescription)
            XCTAssertFalse(downloaded.buttons["VideoPlayer.close"].exists)
            capture("downloaded-video-fullscreen")
            nativeClose.tap()
            XCTAssertTrue(video.waitForNonExistence(timeout: 8), downloaded.debugDescription)
            XCTAssertTrue(videoRow.isHittable)
            openDownloadManager(downloaded)
            XCTAssertTrue(downloaded.buttons["Downloads.select"].waitForExistence(timeout: 10))
            XCTAssertFalse(downloaded.staticTexts["Soft Cap"].exists)
            XCTAssertFalse(downloaded.buttons["Downloads.deleteSelected"].exists)
            capture("downloads-manager-populated")
            downloaded.buttons["Downloads.select"].tap()
            XCTAssertFalse(downloaded.buttons["Downloads.deleteSelected"].exists)
            capture("downloads-select-none")
            let selectAll = downloaded.buttons["Select all"]
            XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
            selectAll.tap()
            XCTAssertTrue(downloaded.buttons["Downloads.deleteSelected"].exists)
            downloaded.buttons["Deselect all"].tap()
            XCTAssertFalse(downloaded.buttons["Downloads.deleteSelected"].exists)
            let row = downloaded.staticTexts[title].firstMatch
            for _ in 0 ..< 5 where !row.isHittable {
                downloaded.swipeUp()
            }
            XCTAssertTrue(row.isHittable)
            row.tap()
            capture("downloads-select-one")
            let delete = downloaded.buttons["Downloads.deleteSelected"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            XCTAssertTrue(delete.isHittable)
            delete.tap()
            XCTAssertTrue(downloaded.alerts["Delete downloads?"].waitForExistence(timeout: 5))
            capture("downloads-delete-confirmation")
            if createdHere {
                downloaded.alerts.buttons["Delete download"].tap()
            } else {
                downloaded.alerts.buttons["Cancel"].tap()
            }
        }

        func testLargeTextDownloadedRows() {
            let settings = launch("settings")
            let theme = settings.buttons["Settings.theme"]
            for _ in 0 ..< 8 where !theme.isHittable {
                settings.swipeUp()
            }
            XCTAssertTrue(theme.waitForExistence(timeout: 10))
            theme.tap(); settings.buttons["Gus Default"].firstMatch.tap()
            guard let item = media.first(where: { $0["type"] == "Movie" && ($0["name"] ?? "").contains("Sneeze") }), let id = item["id"], let title = item["name"] else { return XCTFail("Missing rights-cleared long-title movie") }
            let detail = launch("item/" + id)
            XCTAssertTrue(waitForMovieDetail(detail))
            let download = detail.buttons["Download"].firstMatch
            let createdHere = download.waitForExistence(timeout: 5)
            if createdHere {
                download.tap()
                capture("download-in-progress", waitsForLoading: false)
            }
            let browse = launch("downloaded")
            XCTAssertTrue(browse.staticTexts[title].firstMatch.waitForExistence(timeout: 90))
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCUIDevice.shared.orientation = .portrait
            }
            let large = launch("downloaded", largeText: true)
            XCTAssertTrue(large.staticTexts[title].firstMatch.waitForExistence(timeout: 30))
            if UIDevice.current.userInterfaceIdiom == .pad {
                let hide = large.buttons["Hide sidebar"]
                if hide.isHittable {
                    hide.tap()
                }
                XCTAssertTrue(large.sidebarToggle.waitForExistence(timeout: 5))
            }
            capture("downloads-browse-large-text")
            openDownloadManager(large)
            let row = large.staticTexts[title].firstMatch
            for _ in 0 ..< 12 where !row.isHittable {
                large.swipeUp()
            }
            XCTAssertTrue(row.isHittable)
            capture("downloads-manage-large-text")
            let normal = launch("downloaded")
            if createdHere {
                openDownloadManager(normal)
                normal.buttons["Downloads.select"].tap()
                let select = normal.staticTexts[title].firstMatch
                for _ in 0 ..< 8 where !select.isHittable {
                    normal.swipeUp()
                }
                XCTAssertTrue(select.isHittable); select.tap()
                let delete = normal.buttons["Downloads.deleteSelected"]
                for _ in 0 ..< 8 where !delete.isHittable {
                    normal.swipeDown()
                }
                delete.tap()
                XCTAssertTrue(normal.alerts["Delete downloads?"].waitForExistence(timeout: 5))
                normal.alerts.buttons["Delete download"].tap()
            }
        }

        /// Hidden categories remain available even when the demo has no matching server view.
        func testOptionalPhotoAndLiveTVSections() {
            for title in ["Photos", "Live TV"] {
                let settings = launch("settings")
                XCTAssertTrue(waitForRoot(settings))
                let nav = settings.buttons["Navigation"].firstMatch
                for _ in 0 ..< 6 where !nav.isHittable {
                    settings.swipeUp()
                }
                XCTAssertTrue(nav.isHittable)
                nav.tap()
                XCTAssertTrue(settings.buttons["Edit"].waitForExistence(timeout: 10))
                settings.buttons["Edit"].tap()
                let categoryID = title == "Photos" ? "photos" : "livetv"
                let hidden = settings.buttons["Navigation.show.category." + categoryID].firstMatch
                for _ in 0 ..< 7 {
                    if hidden.isHittable, hidden.frame.maxY < settings.frame.height - 140 {
                        break
                    }
                    settings.swipeUp()
                }
                capture("navigation-optional-edit")
                if hidden.isHittable {
                    hidden.tap()
                    XCTAssertTrue(hidden.waitForNonExistence(timeout: 10))
                }
                settings.buttons["Done"].firstMatch.tap()
                let app = settings
                XCTAssertTrue(openDestination("Home", app))
                XCTAssertTrue(openDestination(title, app))
                capture(title == "Photos" ? "photos" : "live-tv")
                if title == "Photos" {
                    let albums = app.buttons["Albums"].firstMatch
                    if albums.waitForExistence(timeout: 5) {
                        albums.tap()
                        capture("photos-albums")
                        if let mode = button("Library.displayMode", app) {
                            mode.tap()
                            capture("photos-albums-list")
                        }
                    }
                }
            }
        }

        private func launch(_ route: String?, largeText: Bool = false, appearance: String = "light", keywordOnly: Bool = false, environment: [String: String] = [:]) -> XCUIApplication {
            let app = XCUIApplication()
            app.terminate()
            app.launchEnvironment.merge(environment) { _, new in new }
            app.launchArguments = ["--gus-skip-session-restore", "--gus-disable-cloud-sync", "-dev.ericslutz.gus.appearance", appearance, "-dev.ericslutz.gus.contentRatingLimit", "off"]
            if keywordOnly {
                app.launchArguments.append("--gus-intelligence-test-unsupported")
            }
            if largeText {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            if let route {
                app.launchArguments += ["--gus-demo-server", "--gus-route", route]
            }
            app.launch()
            return app
        }

        private func waitForMovieDetail(_ app: XCUIApplication) -> Bool {
            app.buttons[UIDevice.current.userInterfaceIdiom == .pad ? "Detail.play" : "ContentLink.detailDone"].waitForExistence(timeout: 30)
        }

        private func waitForRoot(_ app: XCUIApplication) -> Bool {
            if UIDevice.current.userInterfaceIdiom == .pad {
                return app.sidebarToggle.waitForExistence(timeout: 30)
            }
            return app.tabBars.firstMatch.waitForExistence(timeout: 30)
        }

        private func openDestination(_ title: String, _ app: XCUIApplication) -> Bool {
            let titles = title == "Shows" ? ["Shows", "Series"] : [title]
            if UIDevice.current.userInterfaceIdiom == .pad {
                let sidebar = app.collectionViews["Sidebar"].firstMatch
                let show = app.buttons["Show sidebar"]
                if show.isHittable {
                    show.tap()
                }
                let row = sidebar.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'Navigation.' AND label IN %@", titles)).firstMatch
                guard sidebar.waitForExistence(timeout: 5) else { return false }
                for _ in 0 ..< 5 {
                    if row.exists, row.isHittable {
                        row.tap(); return true
                    }
                    if title == "Search" || title == "Home" {
                        sidebar.swipeDown()
                    } else {
                        sidebar.swipeUp()
                    }
                }
                return false
            }
            if let tab = app.tabBars.buttons.matching(NSPredicate(format: "label IN %@", titles)).allElementsBoundByIndex.first, tab.isHittable {
                tab.tap()
                return true
            }
            guard app.openMoreIndex() else { return false }
            capture("more")
            for _ in 0 ..< 4 {
                if let target = button(title, app), target.isHittable {
                    target.tap(); return true
                }
                app.swipeUp()
            }
            return false
        }

        private func button(_ label: String, _ app: XCUIApplication) -> XCUIElement? {
            app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", label, label)).allElementsBoundByIndex.first
        }

        private func dismissKeyboard(_ app: XCUIApplication) {
            guard app.keyboards.firstMatch.exists else { return }
            // A keyboard can outlive its field briefly during navigation. Tap its
            // native action instead of sending text to an unfocused application.
            let actions = ["Search", "search", "Go", "go", "Done", "done", "Return", "return", "Hide keyboard", "Dismiss keyboard"]
            if let key = app.keyboards.buttons.matching(NSPredicate(format: "label IN %@", actions))
                .allElementsBoundByIndex.first(where: \.isHittable)
            {
                key.tap()
            }
        }

        private func dismissSheet(_ app: XCUIApplication) {
            if let done = button("Close", app) ?? button("Done", app) ?? button("Cancel", app), done.isHittable {
                done.tap()
            } else if let back = button("Back", app), back.isHittable {
                back.tap()
            } else {
                app.swipeDown()
            }
        }

        private func capture(_ name: String, waitsForLoading: Bool = true) {
            // Let ordinary images settle; progress captures must retain active indicators.
            let app = XCUIApplication()
            if waitsForLoading {
                _ = app.activityIndicators.firstMatch.waitForNonExistence(timeout: 15)
            }
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "design-" + name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    final class GusBookDetailUITests: XCTestCase {
        func testBookPrimaryActionOpensReaderWithoutScrolling() throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Small iPhone layout") }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5058"
            app.launchArguments = [
                "--gus-skip-session-restore",
                "--gus-disable-cloud-sync",
                "--gus-demo-server",
                "--gus-intelligence-test-unsupported",
                "--gus-route",
                "libraries",
                "-dev.ericslutz.gus.contentRatingLimit",
                "off",
            ]
            app.launch()
            defer { app.terminate() }
            let library = app.buttons["Mixed Library"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 25), app.debugDescription)
            library.tap()
            let book = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Fixture Printed Book")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(book.isHittable, app.debugDescription)
            book.tap()
            let read = app.buttons["Detail.read"].firstMatch
            XCTAssertTrue(read.waitForExistence(timeout: 15))
            XCTAssertTrue(["Read", "Continue reading"].contains(read.label))
            XCTAssertTrue(read.isHittable)
            read.tap()
            XCTAssertTrue(app.buttons["BookReader.settings"].waitForExistence(timeout: 25))
        }

        func testSharePresentsTheOriginalBookInSystemActivities() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment["GUS_DEMO_URL"] = ProcessInfo.processInfo.environment["GUS_BOOK_SHARE_FIXTURE_URL"] ?? "http://127.0.0.1:5058"
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                "--gus-route", "item/42000000000000000000000000000001",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
            ]
            app.launch()
            defer { app.terminate() }
            let menu = app.buttons["Detail.actions"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 25))
            menu.tap()
            let share = app.buttons["Book.share"].firstMatch
            XCTAssertEqual(share.label, "Share")
            share.tap()
            let prepared = app.buttons["Book.sharePreparedFile"].firstMatch
            XCTAssertTrue(prepared.waitForExistence(timeout: 15))
            prepared.tap()
            let filename = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "Fixture original edition")).firstMatch
            XCTAssertTrue(filename.waitForExistence(timeout: 15), app.debugDescription)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Book native share sheet"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        func testBookStatusActionsRemainAvailableAfterEachChange() {
            continueAfterFailure = false
            let app = XCUIApplication()
            defer { app.terminate() }
            for index in 1 ... 2 {
                app.terminate()
                launchBookDetail(index, in: app)
                let menu = app.buttons["Detail.actions"].firstMatch
                XCTAssertTrue(menu.waitForExistence(timeout: 25))
                let complete = app.buttons["Detail.bookComplete"].firstMatch
                let resetAction = app.buttons["Detail.bookReset"].firstMatch
                menu.tap()
                XCTAssertEqual(complete.label, index == 1 ? "Mark as read" : "Mark as finished")
                XCTAssertEqual(resetAction.label, index == 1 ? "Mark as unread" : "Mark as unfinished")
                complete.tap()

                menu.tap()
                XCTAssertTrue(complete.exists)
                let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: resetAction)
                XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
                resetAction.tap()
                let progress = app.descendants(matching: .any)["Detail.bookProgress"].firstMatch
                XCTAssertTrue(progress.waitForNonExistence(timeout: 10))
                XCTAssertTrue(app.buttons[index == 1 ? "Read" : "Play"].firstMatch.exists)
            }
        }

        func testReaderControlsAndAnimationPreference() {
            continueAfterFailure = false
            let app = XCUIApplication()
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            launchBookDetail(1, in: app, destination: isPad ? "play" : "item")
            defer { app.terminate() }

            let read = app.buttons.matching(NSPredicate(format: "label IN %@", ["Read", "Continue reading"])).firstMatch
            func tapRead() {
                XCTAssertTrue(read.waitForExistence(timeout: 25))
                for _ in 0 ..< 8 where !read.isHittable {
                    app.swipeUp()
                }
                XCTAssertTrue(read.isHittable)
                read.tap()
            }
            if !isPad {
                tapRead()
            }
            let close = app.buttons["BookReader.done"].firstMatch
            let settings = app.buttons["BookReader.settings"].firstMatch
            let progress = app.descendants(matching: .any)["BookReader.progress"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 25))
            XCTAssertTrue(progress.waitForExistence(timeout: 10))
            let location = progress.label
            let pageCenter = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            pageCenter.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertFalse(progress.exists)
            pageCenter.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertEqual(progress.label, location)

            settings.tap()
            XCTAssertTrue(app.navigationBars["Reading settings"].waitForExistence(timeout: 5))
            let animation = app.switches["Animate page turns"].firstMatch
            let reset = app.buttons["Reset to defaults"].firstMatch
            for _ in 0 ..< 5 where !reset.isHittable {
                app.swipeUp()
            }
            reset.tap()
            for _ in 0 ..< 5 where !animation.isHittable {
                app.swipeDown()
            }
            XCTAssertEqual(animation.value as? String, "1")
            // The accessible switch spans the row. Hit the actual trailing
            // control, which can have a smaller touch target than its label.
            animation.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            let switchedOff = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: animation)
            XCTAssertEqual(XCTWaiter.wait(for: [switchedOff], timeout: 5), .completed)
            app.buttons["Done"].tap()
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()

            if isPad {
                app.terminate()
                launchBookDetail(1, in: app, destination: "play")
            } else {
                tapRead()
            }
            XCTAssertTrue(settings.waitForExistence(timeout: 25))
            settings.tap()
            for _ in 0 ..< 5 where !animation.isHittable {
                app.swipeUp()
            }
            XCTAssertEqual(animation.value as? String, "0")
            for _ in 0 ..< 5 where !reset.isHittable {
                app.swipeUp()
            }
            reset.tap()
            app.buttons["Done"].tap()
        }

        private func launchBookDetail(_ index: Int, in app: XCUIApplication, destination: String = "item") {
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5058"
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                "--gus-route", "\(destination)/4200000000000000000000000000000\(index)",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
            ]
            app.launch()
        }

        func testAudiobookSynopsisAtLargestTextSize() throws {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5058"
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                "--gus-route", "item/42000000000000000000000000000002",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            ]
            app.launch()
            defer { app.terminate() }
            let byline = app.staticTexts["Narrated by Fixture Reader"].firstMatch
            XCTAssertTrue(byline.waitForExistence(timeout: 25))
            let showMore = app.buttons["Detail.fullSynopsis"].firstMatch
            for _ in 0 ..< 8 where !showMore.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(showMore.isHittable)
            showMore.tap()
            let heading = app.staticTexts["Synopsis.heading"].firstMatch
            XCTAssertTrue(heading.waitForExistence(timeout: 10))
            XCTAssertEqual(heading.label, "Fixture Audiobook")
            XCTAssertTrue(app.staticTexts["Synopsis.body"].firstMatch.label.contains("A second paragraph."))
            try app.performAccessibilityAudit(for: [.sufficientElementDescription])
        }

        func testMixedLibraryBookAndAudiobookDetails() {
            continueAfterFailure = false
            let app = XCUIApplication()
            defer { app.terminate() }
            for (index, title, action) in [
                (1, "Fixture Printed Book", "Continue reading"),
                (2, "Fixture Audiobook", "Resume"),
            ] {
                app.terminate()
                app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5058"
                app.launchArguments = [
                    "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                    "--gus-route", "item/4200000000000000000000000000000\(index)",
                    "-dev.ericslutz.gus.contentRatingLimit", "off",
                ]
                app.launch()
                XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 25))
                XCTAssertTrue(app.buttons[action].firstMatch.exists)
                XCTAssertTrue(app.descendants(matching: .any)["Detail.bookProgress"].firstMatch.exists)
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = title
                screenshot.lifetime = .keepAlways
                add(screenshot)
                XCTAssertFalse(app.staticTexts["Cast & crew"].exists)
                XCTAssertFalse(app.staticTexts["Fixture Studio"].exists)

                XCTAssertFalse(app.staticTexts["Credits"].exists)
                XCTAssertTrue(app.staticTexts["By Fixture Author"].exists)
                if index == 2 {
                    XCTAssertTrue(app.staticTexts["Narrated by Fixture Reader"].exists)
                    XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Released 2025", "Duration")).firstMatch.exists)
                } else {
                    XCTAssertTrue(app.staticTexts["Published 2024"].exists)
                    XCTAssertFalse(app.buttons["Share"].exists)
                }

                let menu = app.buttons["Detail.actions"].firstMatch
                menu.tap()
                XCTAssertEqual(app.buttons["Detail.bookComplete"].firstMatch.label, index == 1 ? "Mark as read" : "Mark as finished")
                XCTAssertEqual(app.buttons["Detail.bookReset"].firstMatch.label, index == 1 ? "Mark as unread" : "Mark as unfinished")
                XCTAssertEqual(app.buttons["Book.share"].exists, index == 1)
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).tap()

                let preview = app.staticTexts["Detail.heroOverview"].firstMatch
                XCTAssertFalse(preview.label.contains(#"\n"#))
                let showMore = app.buttons["Detail.fullSynopsis"].firstMatch
                for _ in 0 ..< 4 where !showMore.isHittable {
                    app.swipeUp()
                }
                showMore.tap()
                XCTAssertTrue(app.staticTexts["Synopsis.heading"].firstMatch.waitForExistence(timeout: 5))
                let end = index == 1 ? "Second printed paragraph." : "A second paragraph."
                let fullText = app.staticTexts["Synopsis.body"].firstMatch
                XCTAssertTrue(fullText.label.contains("\n\n" + end))
                app.buttons["Synopsis.done"].tap()

                let genre = app.staticTexts[index == 1 ? "Fantasy" : "Movie, TV & Video Game Tie-Ins"].firstMatch
                for _ in 0 ..< 5 where !genre.exists {
                    app.swipeUp()
                }
                XCTAssertTrue(genre.exists)
                XCTAssertTrue(app.staticTexts["Adventure"].exists)
            }
        }

        private func openShelf(_ destination: String, in app: XCUIApplication) {
            if UIDevice.current.userInterfaceIdiom == .pad {
                let show = app.buttons["Show sidebar"]
                if show.isHittable {
                    show.tap()
                }
                let row = app.descendants(matching: .any).matching(NSPredicate(
                    format: "identifier BEGINSWITH %@ AND label == %@", "Navigation.section.", destination
                )).firstMatch
                let sidebar = app.collectionViews.firstMatch
                XCTAssertTrue(sidebar.waitForExistence(timeout: 25))
                for _ in 0 ..< 5 where !row.isHittable {
                    sidebar.swipeUp()
                }
                XCTAssertTrue(row.isHittable)
                row.tap()
                XCTAssertTrue(app.navigationBars[destination].waitForExistence(timeout: 10))
                return
            }
            let home = app.tabBars.buttons["Home"].firstMatch
            XCTAssertTrue(home.waitForExistence(timeout: 25))
            home.tap()
            let tab = app.tabBars.buttons[destination].firstMatch
            if tab.isHittable {
                tab.tap()
            } else {
                XCTAssertTrue(app.openMoreIndex())
                let entry = app.buttons[destination].firstMatch
                XCTAssertTrue(entry.waitForExistence(timeout: 15))
                entry.tap()
            }
            XCTAssertTrue(app.navigationBars[destination].waitForExistence(timeout: 10))
        }

        func testEditBookSeriesAndReviewPartialSave() throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Uses the compact navigation tabs") }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5059"
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
            ]
            app.launch()
            defer { app.terminate() }
            openShelf("Books", in: app)

            let new = app.buttons["New series"].firstMatch
            XCTAssertTrue(new.waitForExistence(timeout: 15))
            new.tap()
            let bookID = "42000000000000000000000000000001"
            let member = app.buttons["BookSeries.member." + bookID].firstMatch
            XCTAssertTrue(member.waitForExistence(timeout: 10))
            member.tap()
            XCTAssertTrue(member.isSelected)
            let name = app.textFields["Name"].firstMatch
            name.tap()
            name.typeText("Created Series")
            XCTAssertEqual(name.value as? String, "Created Series")
            let review = app.buttons["Review changes"].firstMatch
            XCTAssertTrue(review.isEnabled)
            review.tap()
            let save = app.buttons["Save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 8))
            XCTAssertTrue(save.isEnabled)
            let preview = app.descendants(matching: .any)["BookSeries.review." + bookID].firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            XCTAssertTrue(preview.label.contains("Fixture Printed Book"))
            XCTAssertTrue(preview.label.contains("Created Series"))
            save.tap()
            let created = app.buttons["Created Series"].firstMatch
            XCTAssertTrue(created.waitForExistence(timeout: 20))

            app.buttons["Fixture Saga"].firstMatch.tap()
            let edit = app.buttons["Edit series"].firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 12))
            edit.tap()
            name.tap()
            name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Fixture Saga".count) + "Interrupted Series")
            XCTAssertEqual(name.value as? String, "Interrupted Series")
            XCTAssertTrue(review.isEnabled)
            review.tap()
            XCTAssertTrue(save.waitForExistence(timeout: 8))
            save.tap()

            let confirmed = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "BookSeries.confirmed.")).firstMatch
            let unconfirmed = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "BookSeries.unconfirmed.")).firstMatch
            XCTAssertTrue(confirmed.waitForExistence(timeout: 20))
            XCTAssertTrue(unconfirmed.exists)
            XCTAssertEqual(Set([confirmed.label, unconfirmed.label]), ["First Volume", "Second Volume"])
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Fixture Saga"].waitForExistence(timeout: 10))
        }

        func testCustomCollectionAcrossBookShelves() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5059"
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
            ]
            app.launch()
            defer { app.terminate() }
            openShelf("Books", in: app)
            let book = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Printed Book")).firstMatch
            XCTAssertTrue(book.waitForExistence(timeout: 12))
            book.press(forDuration: 1)
            app.buttons["Add to collection"].firstMatch.tap()
            let name = "Reading Together"
            let field = app.textFields["Name"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText(name)
            XCTAssertEqual(field.value as? String, name)
            field.typeText("\n")
            let create = app.buttons["Create and add"].firstMatch
            XCTAssertTrue(create.isEnabled)
            create.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 10))

            let link = app.buttons["Library.collections"].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 10))
            link.tap()
            let collection = app.staticTexts[name].firstMatch
            XCTAssertTrue(collection.waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Empty Collection"].firstMatch.exists)
            collection.tap()
            XCTAssertTrue(app.staticTexts["Fixture Printed Book"].firstMatch.waitForExistence(timeout: 10))
            app.navigationBars.buttons["More"].firstMatch.tap()
            app.buttons["Add titles"].firstMatch.tap()
            app.buttons["Audiobooks"].firstMatch.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("Fixture Audiobook")
            let audio = app.buttons["Fixture Audiobook"].firstMatch
            XCTAssertTrue(audio.waitForExistence(timeout: 12))
            audio.tap()
            let add = app.navigationBars.buttons["Add"].firstMatch
            if !add.isHittable {
                let closeSearch = app.buttons["close"].firstMatch
                XCTAssertTrue(closeSearch.waitForExistence(timeout: 5))
                closeSearch.tap()
            }
            XCTAssertTrue(add.isEnabled)
            add.tap()
            XCTAssertTrue(app.staticTexts["Fixture Audiobook"].firstMatch.waitForExistence(timeout: 15))
            openShelf("Audiobooks", in: app)
            link.tap()
            XCTAssertTrue(collection.waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Empty Collection"].firstMatch.exists)
            app.buttons["All"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["Empty Collection"].firstMatch.waitForExistence(timeout: 10))

            openShelf("Movies", in: app)
            link.tap()
            XCTAssertTrue(app.staticTexts["No matching collections"].waitForExistence(timeout: 10))
            XCTAssertFalse(collection.exists)
            openShelf("Collections", in: app)
            XCTAssertTrue(collection.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Empty Collection"].firstMatch.exists)
        }

        func testFormatsBrowseTheSameMixedLibrarySeparately() {
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCUIDevice.shared.orientation = .landscapeLeft
            }
            defer {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    XCUIDevice.shared.orientation = .portrait
                }
            }
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5058"
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-disable-cloud-sync", "--gus-demo-server",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
            ]
            app.launch()
            defer { app.terminate() }
            for (destination, title, other) in [
                ("Books", "Fixture Printed Book", "Fixture Audiobook"),
                ("Audiobooks", "Fixture Audiobook", "Fixture Printed Book"),
            ] {
                openShelf(destination, in: app)
                let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
                XCTAssertTrue(card.waitForExistence(timeout: 12))
                XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", other)).firstMatch.exists)
                XCTAssertTrue(card.label.contains("Fixture Author"))
                XCTAssertTrue(card.label.contains(destination == "Books" ? "2024" : "2025"))

                let stack = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Saga")).firstMatch
                XCTAssertTrue(stack.waitForExistence(timeout: 10))
                if destination == "Books" {
                    XCTAssertEqual(stack.value as? String, "Fixture Author · 2 books")
                    app.buttons["Library.displayMode"].tap()
                    XCTAssertEqual(stack.value as? String, "Fixture Author · 2 books")
                    XCTAssertTrue(card.label.contains("Fixture Author"))
                    XCTAssertTrue(card.label.contains("2024"))
                    XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "First Volume")).firstMatch.exists)
                }
                stack.tap()
                let member = destination == "Books" ? "First Volume" : "Spoken Volume"
                let memberButton = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", member)).firstMatch
                XCTAssertTrue(memberButton.waitForExistence(timeout: 10))
                XCTAssertTrue(memberButton.label.contains("Fixture Author"))
                memberButton.tap()
                XCTAssertTrue(app.staticTexts[member].firstMatch.waitForExistence(timeout: 10))
                XCTAssertEqual(app.staticTexts["Detail.heroOverview"].firstMatch.label, "A short synopsis.")
                XCTAssertFalse(app.buttons["Detail.fullSynopsis"].exists)
            }
        }
    }
#endif
