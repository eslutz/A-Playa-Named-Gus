import XCTest
#if os(iOS)
    import UIKit
#endif

@MainActor
final class GusLaunchUITests: XCTestCase {
    func testConnectScreenRendersOnLaunch() {
        let app = makeApp()
        app.launch()

        XCTAssertTrue(connectButton(in: app).waitForExistence(timeout: 5))
    }

    #if os(macOS)
        func testMacForYouInvitationKeyboardChoices() {
            continueAfterFailure = false
            let app = makeApp()
            defer { app.terminate() }
            for appearance in ["light", "dark"] {
                let enable = appearance == "dark"
                app.launchArguments = [
                    "--gus-skip-session-restore", "--gus-debug-preview-session", "--gus-disable-cloud-sync",
                    "--gus-intelligence-test-local", "--gus-intelligence-test-suite", UUID().uuidString,
                    "-dev.ericslutz.gus.appearance", appearance,
                ]
                app.launch()
                let sheet = app.sheets.firstMatch
                let allow = sheet.buttons["Intelligence.prompt.allow"]
                let decline = sheet.buttons["Intelligence.prompt.decline"]
                XCTAssertTrue(allow.waitForExistence(timeout: 15), app.debugDescription)
                XCTAssertTrue(allow.isHittable && decline.isHittable)
                XCTAssertEqual(allow.frame.midY, decline.frame.midY, accuracy: 2)
                XCTAssertGreaterThan(allow.frame.minX, decline.frame.maxX)
                XCTAssertTrue(sheet.staticTexts["Intelligence.prompt.message"].exists)
                XCTAssertTrue(sheet.staticTexts["Intelligence.prompt.settingsPath"].exists)
                let image = XCTAttachment(screenshot: sheet.screenshot())
                image.name = "mac-for-you-" + appearance
                image.lifetime = .keepAlways
                add(image)

                app.typeKey(enable ? .return : .escape, modifierFlags: [])
                XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
                app.terminate()
                app.launch()
                XCTAssertTrue(app.windows["Gus.Browser"].waitForExistence(timeout: 10))
                XCTAssertFalse(allow.waitForExistence(timeout: 3))
                let shelf = app.windows["Gus.Browser"].descendants(matching: .any)
                    .matching(NSPredicate(format: "identifier == %@", "ForYou.heading")).firstMatch
                if enable {
                    XCTAssertTrue(shelf.waitForExistence(timeout: 15), app.debugDescription)
                } else {
                    XCTAssertFalse(shelf.exists)
                }
                app.terminate()
            }
        }
    #endif

    #if os(visionOS)
        func testVisionForYouInvitationRecordsDecline() {
            continueAfterFailure = false
            let app = makeApp()
            app.launchArguments += ["--gus-debug-preview-session", "--gus-disable-cloud-sync", "--gus-intelligence-test-local", "--gus-intelligence-test-suite", UUID().uuidString]
            app.launch()
            defer { app.terminate() }

            let decline = app.buttons["Intelligence.prompt.decline"]
            XCTAssertTrue(decline.waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertTrue(decline.isHittable)
            XCTAssertTrue(app.buttons["Intelligence.prompt.allow"].isHittable)
            XCTAssertTrue(app.staticTexts["Intelligence.prompt.message"].exists)
            capture("vision-for-you-invitation")
            decline.tap()
            XCTAssertTrue(decline.waitForNonExistence(timeout: 5))
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["Search"].firstMatch.waitForExistence(timeout: 20))
            XCTAssertFalse(decline.exists)
        }

        func testVisionSearchLeadsTabBarAndHomeOpensByDefault() {
            continueAfterFailure = false
            let app = makeApp()
            app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "--gus-debug-preview-session", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported"]
            app.launch()
            defer { app.terminate() }

            let homeTitle = app.navigationBars["Home"]
            XCTAssertTrue(homeTitle.waitForExistence(timeout: 20), app.debugDescription)
            let search = app.buttons["Search"].firstMatch
            let home = app.buttons["Home"].firstMatch
            XCTAssertTrue(search.isHittable, app.debugDescription)
            XCTAssertTrue(home.isHittable, app.debugDescription)
            XCTAssertLessThan(search.frame.midY, home.frame.midY)
            search.tap()
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
            home.tap()
            XCTAssertTrue(homeTitle.waitForExistence(timeout: 10), app.debugDescription)
        }

        func testVisionLiveTVKeepsSelectorAboveContent() {
            continueAfterFailure = false
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5064"
            app.launchEnvironment["GUS_DEMO_USERNAME"] = "live-dvr"
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "libraries"]
            app.launch()
            defer { app.terminate() }
            let library = app.buttons["Live TV"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 20), app.debugDescription)
            library.tap()
            let channels = app.buttons["Channels"].firstMatch
            XCTAssertTrue(channels.waitForExistence(timeout: 10), app.debugDescription)
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Fixture One", "2.1")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
            let original = channels.frame.midY
            capture("vision-channel-lineup")
            app.buttons["Scheduled"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["No scheduled recordings"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertEqual(channels.frame.midY, original, accuracy: 2)
            app.buttons["Guide"].firstMatch.tap()
            let date = app.descendants(matching: .any)["LiveTV.guide.date"].firstMatch
            XCTAssertTrue(date.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertEqual(channels.frame.midY, original, accuracy: 2)
            XCTAssertFalse(app.segmentedControls["LiveTV.guide.layout"].exists)
            capture("vision-guide")
            date.tap()
            capture("vision-guide-date-picker")
        }

        func testVisionEpisodeActionsFitBelowResume() async throws {
            let base = try await navigationFixture()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "item/49010000000000000000000000000001"]
            app.launch()
            defer { app.terminate() }

            let play = app.buttons["Detail.play"].firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 20), app.debugDescription)
            let first = app.buttons["Detail.nextUp"].firstMatch
            XCTAssertTrue(first.isHittable)
            XCTAssertGreaterThan(first.frame.midY, play.frame.maxY)
            for identifier in ["Detail.restart", "Detail.favorite", "SharePlay", "Detail.download"] {
                let button = app.buttons[identifier].firstMatch
                XCTAssertTrue(button.isHittable, identifier)
                XCTAssertEqual(button.frame.midY, first.frame.midY, accuracy: 2, identifier)
            }
            capture("vision-episode-action-row")
        }

        private func nativeVisionClose(in app: XCUIApplication) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier IN %@", [
                "UIA.LinearMediaKit.PlayerView.close", "UIA.LinearMediaKit.PlaybackControls.close",
            ])).firstMatch
        }

        func testVisionNextUpMovieMenuAndPlayback() {
            continueAfterFailure = false
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5064"
            app.launchEnvironment["GUS_DEMO_USERNAME"] = "live-viewer"
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported"]
            app.launch()
            defer { app.terminate() }

            let card = app.descendants(matching: .any).matching(identifier: "NextUp.card.media:jellyfin:46010000000000000000000000000003").firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 25), app.debugDescription)
            card.press(forDuration: 2)
            let details = app.buttons["View movie details"].firstMatch
            XCTAssertTrue(details.waitForExistence(timeout: 8), app.debugDescription)
            details.tap()
            XCTAssertTrue(app.buttons["Detail.play"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
            app.terminate()
            app.launch()
            XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 10))
            card.tap()
            let pause = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Pause")).firstMatch
            XCTAssertTrue(pause.waitForExistence(timeout: 25), app.debugDescription)
            nativeVisionClose(in: app).tap()
            XCTAssertTrue(card.wait(for: \.isHittable, toEqual: true, timeout: 10))
        }

        func testVisionChannelPlaysWithVisibleControls() {
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:5064"
            app.launchEnvironment["GUS_DEMO_USERNAME"] = "live-viewer"
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "libraries"]
            app.launch()
            defer { app.terminate() }
            let library = app.buttons["Live TV"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 20))
            library.tap()
            let channel = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture One")).firstMatch
            XCTAssertTrue(channel.waitForExistence(timeout: 10))
            channel.tap()
            let playing = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Pause")).firstMatch
            XCTAssertTrue(playing.waitForExistence(timeout: 25), app.debugDescription)
            let close = app.buttons.matching(NSPredicate(format: "identifier IN %@", [
                "UIA.LinearMediaKit.PlaybackControls.close", "UIA.LinearMediaKit.PlayerView.close",
                "UIA.LinearMediaKit.PlaybackControls.toggle-full-screen-from-inline",
            ])).firstMatch
            if !close.waitForExistence(timeout: 2) {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            XCTAssertTrue(close.waitForExistence(timeout: 8), app.debugDescription)
            close.tap()
            XCTAssertTrue(channel.wait(for: \.isHittable, toEqual: true, timeout: 10))
        }

        func testVisionVideoClosesToOriginWithOneAction() async throws {
            continueAfterFailure = false
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:5064"))
            guard let (data, _) = try? await URLSession.shared.data(from: url.appending(path: "health")),
                  String(decoding: data, as: UTF8.self).contains("gus-live-tv")
            else { throw XCTSkip("Start the local synthetic Live TV playback fixture.") }

            let movieID = "46010000000000000000000000000003"
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = url.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = "live-viewer"
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "item/" + movieID]
            app.launch()
            defer { app.terminate() }

            let play = app.buttons["Detail.play"].firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 20), app.debugDescription)
            try await updateFixture(url, action: "hold-playback", id: movieID)
            // Repeated fixture runs can leave Resume at the final video frame.
            app.buttons["Detail.restart"].firstMatch.tap()
            let openedWhileLoading = nativeVisionClose(in: app).waitForExistence(timeout: 10)
            let showedAppClose = app.buttons["VideoPlayer.close"].exists
            let loadingControls = XCTAttachment(string: app.debugDescription)
            loadingControls.name = "Native controls before stream resolution"
            loadingControls.lifetime = .keepAlways
            add(loadingControls)
            try await updateFixture(url, action: "release-playback", id: movieID)
            XCTAssertTrue(openedWhileLoading, app.debugDescription)
            XCTAssertFalse(showedAppClose)

            let closeID = "UIA.LinearMediaKit.PlaybackControls.close"
            let close = app.buttons[closeID].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 35), app.debugDescription)
            XCTAssertFalse(app.buttons["VideoPlayer.close"].exists)
            XCTAssertFalse(app.buttons["UIA.LinearMediaKit.PlaybackControls.toggle-full-screen-from-inline"].exists)
            let window = app.windows.containing(.button, identifier: closeID).firstMatch
            XCTAssertTrue(window.exists, app.debugDescription)
            XCTAssertFalse(close.frame.isEmpty)
            XCTAssertLessThan(close.frame.midX, window.frame.midX)
            XCTAssertLessThan(close.frame.midY, window.frame.midY)
            let pause = app.buttons.matching(identifier: "UIA.LinearMediaKit.PlaybackControls.toggle-playback")
                .matching(NSPredicate(format: "label == %@", "Pause")).firstMatch
            XCTAssertTrue(pause.waitForExistence(timeout: 20), app.debugDescription)
            // Keep controls on screen while XCTest captures their hierarchy.
            pause.tap()
            let paused = app.buttons.matching(identifier: "UIA.LinearMediaKit.PlaybackControls.toggle-playback")
                .matching(NSPredicate(format: "label == %@", "Play")).firstMatch
            XCTAssertTrue(paused.waitForExistence(timeout: 5), app.debugDescription)
            let controls = XCTAttachment(string: app.debugDescription)
            controls.name = "Native fullscreen controls"
            controls.lifetime = .keepAlways
            add(controls)
            close.tap()

            XCTAssertTrue(play.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 10), app.debugDescription)
            XCTAssertTrue(app.buttons["ContentLink.detailDone"].exists, app.debugDescription)
            XCTAssertFalse(close.exists, app.debugDescription)
        }
    #endif

    #if os(iOS) || os(visionOS)
        func testVideoCanCloseDuringPreparationAndAfterFailure() async throws {
            continueAfterFailure = false
            let base = try await navigationFixture()
            let movieID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = "queue-" + movieID
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "item/" + movieID]
            app.launch()
            defer { app.terminate() }

            let play = app.buttons["Detail.play"].firstMatch
            let recoveryClose = app.buttons["VideoPlayer.close"]
            #if os(visionOS)
                let close = nativeVisionClose(in: app)
            #else
                let close = recoveryClose
            #endif
            let failure = app.staticTexts["Can't play this"].firstMatch
            XCTAssertTrue(play.waitForExistence(timeout: 20))
            try await updateFixture(base, action: "hold-playback", id: movieID)
            play.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            #if os(visionOS)
                XCTAssertFalse(recoveryClose.exists, app.debugDescription)
            #else
                XCTAssertTrue(app.activityIndicators.firstMatch.exists)
            #endif
            XCTAssertFalse(failure.exists)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 10), app.debugDescription)

            #if os(visionOS)
                try await updateFixture(base, action: "hold-playback", id: movieID)
                play.tap()
                XCTAssertTrue(close.waitForExistence(timeout: 10))
                try await updateFixture(base, action: "fail-playback", id: movieID)
            #else
                try await updateFixture(base, action: "fail-playback", id: movieID)
                play.tap()
            #endif
            XCTAssertTrue(failure.waitForExistence(timeout: 15))
            #if os(visionOS)
                XCTAssertTrue(close.waitForNonExistence(timeout: 10), app.debugDescription)
            #endif
            XCTAssertTrue(app.buttons["Try again"].isHittable)
            XCTAssertTrue(recoveryClose.isHittable)
            recoveryClose.tap()
            XCTAssertTrue(recoveryClose.waitForNonExistence(timeout: 5), app.debugDescription)
            XCTAssertFalse(failure.exists)
            XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 10), app.debugDescription)
        }

        private func navigationFixture() async throws -> URL {
            let base = try XCTUnwrap(URL(string: "http://127.0.0.1:5062"))
            let data: Data
            do {
                (data, _) = try await URLSession.shared.data(from: base.appending(path: "health"))
            } catch let error as URLError where error.code == .cannotConnectToHost {
                throw XCTSkip("Run Tests/Fixtures/Servers/book-details-fixture.py --navigation for the profile and season fixtures.")
            }
            let health = try JSONDecoder().decode([String: String].self, from: data)
            XCTAssertEqual(health["fixture"], "gus-navigation", "Run Tests/Fixtures/Servers/book-details-fixture.py --navigation")
            return base
        }

        private func updateFixture(_ base: URL, action: String, id: String) async throws {
            var request = URLRequest(url: base.appending(path: "fixture/" + action + "/" + id))
            request.httpMethod = "POST"
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        }
    #endif

    #if os(iOS)
        func testLocalServersClosesBackToConnect() {
            continueAfterFailure = false
            let app = makeApp()
            app.launch()
            let find = app.buttons["Find a local server"]
            for _ in 0 ..< 4 where !find.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(find.isHittable)
            find.tap()

            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let permission = system.alerts.firstMatch
            let prompt = permission.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "local network")).firstMatch
            if prompt.waitForExistence(timeout: 2) {
                permission.buttons.matching(NSPredicate(format: "label IN %@", ["Don’t Allow", "Don't Allow"])).firstMatch.tap()
            }
            let sheet = app.navigationBars["Local servers"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            let close = sheet.buttons["Close"]
            XCTAssertTrue(close.isHittable)
            close.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
            XCTAssertTrue(find.isHittable)
        }

        func testAgeRangeOfferCanBeDeferredAcrossLaunches() async throws {
            continueAfterFailure = false
            let base = try await navigationFixture()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            app.launchArguments += ["--gus-demo-server", "--gus-test-age-offer", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "settings"]
            app.launch()
            defer { app.terminate() }

            let later = app.buttons["Not now"]
            XCTAssertTrue(later.waitForExistence(timeout: 20))
            XCTAssertTrue(app.buttons["Check age range"].isHittable)
            later.tap()
            XCTAssertTrue(app.buttons["Settings.profile"].waitForExistence(timeout: 15))
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["Settings.profile"].waitForExistence(timeout: 15))
            XCTAssertFalse(later.exists)
        }

        func testProfileQuickConnectRejectsExpiredCodesAndAuthorizes() async throws {
            continueAfterFailure = false
            let app = try await openProfileFixture("profile-enabled")
            defer { app.terminate() }
            let authorizer = app.buttons["Profile.quickConnect"]
            for _ in 0 ..< 6 {
                if authorizer.isHittable, authorizer.frame.maxY < app.frame.maxY - 50 {
                    break
                }
                app.swipeUp()
            }
            XCTAssertTrue(authorizer.isHittable)
            authorizer.tap()
            let field = app.textFields["Six-digit code"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            let authorize = app.buttons["Authorize device"]
            field.tap()
            field.typeText("12345")
            XCTAssertFalse(authorize.isEnabled)
            field.typeText("6")
            authorize.tap()
            XCTAssertTrue(app.staticTexts["That code is invalid or has expired. Get a new code on the other device."].waitForExistence(timeout: 10))
            field.tap()
            field.typeText("012345")
            authorize.tap()
            XCTAssertTrue(app.staticTexts["Device authorized."].waitForExistence(timeout: 10))
            XCTAssertFalse(authorize.isEnabled)
        }

        func testProfilePhotoRemovalCanBeCanceledWithQuickConnectDisabled() async throws {
            continueAfterFailure = false
            let app = try await openProfileFixture("profile-disabled")
            defer { app.terminate() }
            let photo = app.buttons["Profile.picture"]
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            photo.tap()
            let remove = app.buttons["Remove photo"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            remove.tap()
            XCTAssertTrue(app.buttons["Profile.save"].isEnabled)
            for _ in 0 ..< 3 {
                app.swipeUp()
            }
            XCTAssertFalse(app.buttons["Profile.quickConnect"].exists)
            app.buttons["Cancel"].firstMatch.tap()
            app.buttons["Settings.profile"].firstMatch.tap()
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["Profile.save"].isEnabled)
            photo.tap()
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
        }

        func testClientLogsOpensRecordedEventFromFullList() async throws {
            continueAfterFailure = false
            let app = try await openProfileFixture("profile-disabled")
            defer { app.terminate() }
            app.buttons["Cancel"].firstMatch.tap()
            let logs = app.buttons["Client logs"].firstMatch
            for _ in 0 ..< 12 where !logs.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(logs.isHittable)
            logs.tap()
            let all = app.buttons["ClientLogs.allEvents"]
            for _ in 0 ..< 6 where !all.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(all.isHittable)
            all.tap()
            let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ClientLogs.event.")).firstMatch
            XCTAssertTrue(event.waitForExistence(timeout: 5))
            event.tap()
            XCTAssertTrue(app.navigationBars["Event details"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Recorded"].exists)
        }

        private func openProfileFixture(_ username: String) async throws -> XCUIApplication {
            let base = try await navigationFixture()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = username
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "settings"]
            app.launch()
            let open = app.buttons["Settings.profile"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 20))
            open.tap()
            XCTAssertTrue(app.textFields["Username"].waitForExistence(timeout: 10))
            return app
        }

        func testProfileCanCloseDuringLoadingAndAfterFailure() async throws {
            continueAfterFailure = false
            let base = try await navigationFixture()
            let userID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = userID
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "settings"]
            app.launch()
            defer { app.terminate() }

            let open = app.buttons["Settings.profile"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 20))
            open.tap()
            let sheet = app.navigationBars["Profile"]
            let close = sheet.buttons["Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            XCTAssertFalse(app.textFields["Username"].exists)
            close.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

            open.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            try await updateFixture(base, action: "fail-profile", id: userID)
            XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 15))
            XCTAssertFalse(app.buttons["Profile.save"].exists)
            close.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
            XCTAssertTrue(open.isHittable)
        }

        func testUnavailableNextUpRowOffersRecoveryWithoutNavigating() async throws {
            continueAfterFailure = false
            let base = try await navigationFixture()
            let account = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = "queue-" + account
            let arguments = app.launchArguments + ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "-nextUpDisplayGrid", "NO", "--gus-route"]
            app.launchArguments = arguments + ["item/" + account]
            app.launch()
            defer { app.terminate() }

            let add = app.buttons["Add to Next Up"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 20))
            add.tap()
            XCTAssertTrue(app.buttons["Remove from Next Up"].firstMatch.waitForExistence(timeout: 10))
            try await updateFixture(base, action: "remove-movie", id: account)
            app.terminate()
            app.launchArguments = arguments + ["home"]
            app.launch()

            let showAll = app.buttons["NextUp.showAll"]
            XCTAssertTrue(showAll.waitForExistence(timeout: 30))
            showAll.tap()
            let status = app.staticTexts["Unavailable on this server"].firstMatch
            XCTAssertTrue(status.waitForExistence(timeout: 20))
            let movie = NSPredicate(format: "label == %@", "Recoverable Movie")
            XCTAssertTrue(app.descendants(matching: .any).matching(movie).firstMatch.exists)
            XCTAssertFalse(app.buttons.matching(movie).firstMatch.exists)
            XCTAssertFalse(app.links.matching(movie).firstMatch.exists)
            let retry = app.buttons["Retry"].firstMatch
            XCTAssertTrue(retry.isHittable)
            retry.tap()
            app.buttons["Choose replacement"].firstMatch.tap()
            let replacement = app.navigationBars["Choose replacement"]
            XCTAssertTrue(replacement.waitForExistence(timeout: 5))
            replacement.buttons["Cancel"].tap()
            XCTAssertTrue(status.waitForExistence(timeout: 5))
            app.buttons["Remove"].firstMatch.tap()
            XCTAssertTrue(status.waitForNonExistence(timeout: 10))
        }

        func testLiveTVPullRefreshUpdatesChannelsAndDismissesProgress() async throws {
            continueAfterFailure = false
            let app = try await launchLiveTVFixture(route: "libraries")
            defer { app.terminate() }
            let library = app.buttons["Live TV"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 15))
            library.tap()
            let first = app.descendants(matching: .any).matching(identifier: "LiveTV.channel.46010000000000000000000000000001").firstMatch
            XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 15))

            let refresh = try XCTUnwrap(URL(string: "http://127.0.0.1:5064/fixture/refresh-next-lineup"))
            _ = try await URLSession.shared.data(from: refresh)
            let start = first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = start.withOffset(CGVector(dx: 0, dy: app.frame.maxY - first.frame.midY - 90))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.4)
            // XCTest waits for native refresh to settle before returning from the drag.
            let updated = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Refreshed Channel")).firstMatch
            XCTAssertTrue(updated.waitForExistence(timeout: 10))
            XCTAssertFalse(app.descendants(matching: .any)["Refreshing"].exists)
            XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue(first.isHittable)
        }

        func testLiveTVChannelAndGuideStopAtEdges() async throws {
            continueAfterFailure = false
            let app = try await launchLiveTVFixture(route: "libraries")
            defer { app.terminate() }
            let (data, _) = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "http://127.0.0.1:5064/health")))
            let health = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard health?["channels"] as? Int == 50 else { throw XCTSkip("Use --long-lineup with --live-tv.") }
            let library = app.buttons["Live TV"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 15))
            library.tap()

            func checkEnds(_ surface: String, first: String, last: String) {
                let viewport = app.descendants(matching: .any).matching(identifier: surface).firstMatch
                XCTAssertTrue(viewport.waitForExistence(timeout: 10))
                let initial = app.buttons[first].firstMatch
                let final = app.buttons[last].firstMatch
                XCTAssertTrue(initial.wait(for: \.isHittable, toEqual: true, timeout: 10))
                let timeline = surface == "LiveTV.guide.grid"
                if timeline, UIDevice.current.userInterfaceIdiom == .phone {
                    let originalX = initial.frame.minX
                    let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4))
                    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -70, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
                    XCTAssertLessThan(initial.frame.minX, originalX - 10)
                }
                let x = initial.frame.minX
                let upper = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.25))
                let lower = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.8))
                upper.press(forDuration: 0.05, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0.1)
                XCTAssertTrue(initial.wait(for: \.isHittable, toEqual: true, timeout: 5))
                XCTAssertFalse(final.isHittable)
                if timeline {
                    XCTAssertEqual(initial.frame.minX, x, accuracy: 2)
                }
                for _ in 0 ..< 20 {
                    if final.isHittable {
                        break
                    }
                    viewport.swipeUp()
                }
                XCTAssertTrue(final.isHittable)
                lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.1)
                XCTAssertTrue(final.isHittable)
                XCTAssertFalse(initial.isHittable)
            }

            checkEnds(
                "LiveTV.channels",
                first: "LiveTV.channel.46010000000000000000000000000001",
                last: "LiveTV.channel.46030000000000000000000000000050"
            )
            XCTAssertFalse(app.buttons["LiveTV.channels.refresh"].exists)
            app.buttons["Guide"].firstMatch.tap()
            let layout = app.segmentedControls["LiveTV.guide.layout"]
            if UIDevice.current.userInterfaceIdiom == .phone {
                XCTAssertTrue(layout.waitForExistence(timeout: 10))
                layout.buttons.element(boundBy: 0).tap()
            }
            let first = "LiveTV.guide.airing.46020000000000000000000000000001"
            checkEnds("LiveTV.guide.grid", first: first, last: "LiveTV.guide.airing.46040000000000000000000000004900")
            if UIDevice.current.userInterfaceIdiom == .phone {
                layout.buttons.element(boundBy: 1).tap()
                checkEnds("LiveTV.guide.list", first: first, last: "LiveTV.guide.airing.46040000000000000000000000004901")
            }
        }

        func testLiveTVGuideToolbarAndLayoutControls() async throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Tests the compact Guide toolbar.") }
            continueAfterFailure = false
            XCUIDevice.shared.orientation = .portrait
            let app = try await launchLiveTVGuide()
            defer { app.terminate() }

            let refresh = app.navigationBars["Live TV"].buttons["LiveTV.guide.refresh"]
            XCTAssertTrue(refresh.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(refresh.isHittable)
            refresh.tap()

            let layout = app.segmentedControls["LiveTV.guide.layout"]
            XCTAssertTrue(layout.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertEqual(layout.buttons.count, 2)
            layout.buttons.element(boundBy: 1).tap()
            let list = app.descendants(matching: .any).matching(identifier: "LiveTV.guide.list").firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 10), app.debugDescription)
            videoScreenshot("live-tv-guide-controls")

            let date = app.descendants(matching: .any).matching(identifier: "LiveTV.guide.date").firstMatch
            XCTAssertTrue(date.isHittable, app.debugDescription)
            date.tap()
            videoScreenshot("live-tv-guide-calendar")
        }

        func testLiveTVGuideRecordsAndTunes() async throws {
            continueAfterFailure = false
            XCUIDevice.shared.orientation = .portrait
            let app = try await launchLiveTVGuide()
            defer {
                app.terminate()
                XCUIDevice.shared.orientation = .portrait
            }
            if UIDevice.current.userInterfaceIdiom == .pad {
                rotate(app, to: .landscapeLeft)
            }
            let grid = app.descendants(matching: .any).matching(identifier: "LiveTV.guide.grid").firstMatch
            XCTAssertTrue(grid.waitForExistence(timeout: 10), app.debugDescription)

            let later = app.buttons["LiveTV.guide.airing.46020000000000000000000000000002"]
            let live = app.buttons["LiveTV.guide.airing.46020000000000000000000000000001"]
            XCTAssertTrue(later.waitForExistence(timeout: 12), app.debugDescription)
            later.tap()
            XCTAssertTrue(app.navigationBars["Fixture Later"].waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertFalse(app.buttons["LiveTV.guide.watch"].exists)
            let record = app.buttons["LiveTV.guide.record"]
            XCTAssertTrue(record.waitForExistence(timeout: 8), app.debugDescription)
            record.tap()
            let confirm = app.alerts["Record program?"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 8), app.debugDescription)
            confirm.buttons["Record"].tap()
            XCTAssertTrue(app.staticTexts["Scheduled"].waitForExistence(timeout: 8), app.debugDescription)
            app.navigationBars.buttons["Close"].firstMatch.tap()

            XCTAssertTrue(live.waitForExistence(timeout: 8))
            live.tap()
            let watch = app.buttons["LiveTV.guide.watch"]
            XCTAssertTrue(watch.waitForExistence(timeout: 8))
            watch.tap()
            assertNativeVideoDismissal(in: app, captureName: "live-tv")
            XCTAssertTrue(live.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(live.isHittable, app.debugDescription)
            if UIDevice.current.userInterfaceIdiom == .phone {
                let channel = app.descendants(matching: .any).matching(identifier: "LiveTV.guide.channel.46010000000000000000000000000002").firstMatch
                XCTAssertTrue(channel.exists, app.debugDescription)
                let channelX = channel.frame.minX
                let programX = later.frame.midX
                let liveStartX = live.frame.minX
                scrollGuideForward(grid, along: channel)
                XCTAssertLessThan(later.frame.midX, programX - 15)
                XCTAssertEqual(channel.frame.minX, channelX, accuracy: 3)
                app.buttons["LiveTV.guide.now"].tap()
                XCTAssertTrue(live.waitForExistence(timeout: 12), app.debugDescription)
                XCTAssertEqual(live.frame.minX, liveStartX, accuracy: 3)
            }
            let guide = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            guide.name = "live-tv-guide"
            guide.lifetime = .keepAlways
            add(guide)
        }

        func testLiveTVGuideViewOnlyAndUnconfirmedRecording() async throws {
            continueAfterFailure = false
            let viewer = try await launchLiveTVGuide(username: "live-viewer", textSize: .accessibilityMedium)
            defer { viewer.terminate() }
            let identifier = UIDevice.current.userInterfaceIdiom == .phone ? "LiveTV.guide.list" : "LiveTV.guide.grid"
            let list = viewer.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 10), viewer.debugDescription)
            let later = viewer.buttons["LiveTV.guide.airing.46020000000000000000000000000002"]
            XCTAssertTrue(later.waitForExistence(timeout: 12))
            later.tap()
            XCTAssertTrue(viewer.navigationBars["Fixture Later"].waitForExistence(timeout: 5))
            XCTAssertFalse(viewer.buttons["LiveTV.guide.record"].exists)
            viewer.terminate()

            let app = try await launchLiveTVGuide()
            defer { app.terminate() }
            let uncertain = app.buttons["LiveTV.guide.airing.46020000000000000000000000000003"]
            XCTAssertTrue(uncertain.waitForExistence(timeout: 12), app.debugDescription)
            let grid = app.descendants(matching: .any).matching(identifier: "LiveTV.guide.grid").firstMatch
            if grid.exists {
                let channel = app.descendants(matching: .any).matching(identifier: "LiveTV.guide.channel.46010000000000000000000000000001").firstMatch
                for _ in 0 ..< 3 {
                    let frame = uncertain.frame
                    if !frame.isEmpty, frame.midX > channel.frame.maxX, frame.midX < grid.frame.maxX {
                        break
                    }
                    scrollGuideForward(grid, along: channel)
                }
            }
            uncertain.tap()
            let record = app.buttons["LiveTV.guide.record"]
            XCTAssertTrue(record.waitForExistence(timeout: 8))
            record.tap()
            let confirm = app.alerts["Record program?"]
            let retry = app.alerts["Retry recording request?"]
            if confirm.waitForExistence(timeout: 5) {
                confirm.buttons["Record"].tap()
            } else {
                XCTAssertTrue(retry.waitForExistence(timeout: 5))
                retry.buttons["Send again"].tap()
            }
            XCTAssertTrue(app.staticTexts["Recording request accepted. Check the schedule to confirm."].waitForExistence(timeout: 8))
            record.tap()
            XCTAssertTrue(retry.waitForExistence(timeout: 8))
            retry.buttons["Cancel"].tap()
            XCTAssertTrue(record.isHittable)
        }

        func testMovieAndRecordingUseFullscreenVideoControls() async throws {
            continueAfterFailure = false
            for (id, title) in [
                ("46010000000000000000000000000003", "movie"),
                ("46010000000000000000000000000004", "recording"),
            ] {
                let app = try await launchLiveTVFixture(route: "item/" + id)
                defer { app.terminate() }
                let play = app.buttons["Detail.play"].firstMatch
                XCTAssertTrue(play.waitForExistence(timeout: 15), app.debugDescription)
                play.tap()
                assertNativeVideoDismissal(in: app, captureName: title)
                XCTAssertTrue(play.waitForExistence(timeout: 8))
                XCTAssertTrue(play.isHittable)
            }
        }

        private func assertNativeVideoDismissal(in app: XCUIApplication, captureName: String) {
            let close = app.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Done"])).firstMatch
            let video = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Video")).firstMatch
            XCTAssertTrue(video.waitForExistence(timeout: 30), app.debugDescription)
            let videoBackground = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4))
            if !close.isHittable {
                videoBackground.tap()
            }
            XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(close.isHittable, app.debugDescription)
            XCTAssertFalse(app.buttons["VideoPlayer.close"].exists)
            videoScreenshot(captureName + "-controls-visible")
            videoBackground.tap()
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !close.isHittable }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 7), .completed, app.debugDescription)
            videoScreenshot(captureName + "-controls-hidden")
            videoBackground.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(close.isHittable)
            close.tap()
            XCTAssertTrue(video.waitForNonExistence(timeout: 8), app.debugDescription)
        }

        private func videoScreenshot(_ name: String) {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }

        private func launchLiveTVGuide(username: String = "live-dvr", textSize: UIContentSizeCategory? = nil) async throws -> XCUIApplication {
            let app = try await launchLiveTVFixture(username: username, route: "libraries", textSize: textSize)
            let library = app.buttons["Live TV"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 20), app.debugDescription)
            library.tap()
            let guide = app.buttons["Guide"].firstMatch
            XCTAssertTrue(guide.waitForExistence(timeout: 10), app.debugDescription)
            guide.tap()
            return app
        }

        private func scrollGuideForward(_ grid: XCUIElement, along channel: XCUIElement) {
            let viewport = grid.frame
            let y = (channel.frame.midY - viewport.minY) / viewport.height
            let start = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: y))
            let end = grid.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: y))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }

        private func launchLiveTVFixture(username: String = "live-dvr", route: String, textSize: UIContentSizeCategory? = nil) async throws -> XCUIApplication {
            let url = URL(string: "http://127.0.0.1:5064")!
            do {
                let (data, _) = try await URLSession.shared.data(from: url.appending(path: "health"))
                guard String(decoding: data, as: UTF8.self).contains("gus-live-tv") else {
                    throw XCTSkip("Start Tests/Fixtures/Servers/book-details-fixture.py --live-tv with a synthetic HLS stream.")
                }
            } catch {
                throw XCTSkip("Start Tests/Fixtures/Servers/book-details-fixture.py --live-tv with a synthetic HLS stream.")
            }
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = url.absoluteString
            app.launchEnvironment["GUS_DEMO_USERNAME"] = username
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", route]
            if let textSize {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize.rawValue]
            }
            app.launch()
            return app
        }

        func testSeasonMenuLoadsSelectedSeasonEpisodes() async throws {
            continueAfterFailure = false
            let base = try await navigationFixture()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", "item/49000000000000000000000000000000"]
            app.launch()
            defer { app.terminate() }

            XCTAssertTrue(app.staticTexts["Navigation Series"].firstMatch.waitForExistence(timeout: 20))
            selectSeason("Second Season", replacing: "First Season", in: app)
            let episode = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Episode of Second Season")).firstMatch
            XCTAssertTrue(episode.waitForExistence(timeout: 10))
            selectSeason("First Season", replacing: "Second Season", in: app)
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Episode of First Season")).firstMatch.waitForExistence(timeout: 10))
        }

        func testSearchSeasonAndEpisodeSurviveRotation() async throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Uses iPhone tab navigation") }
            continueAfterFailure = false
            XCUIDevice.shared.orientation = .portrait
            let app = try await launchNavigationFixture(route: "search")
            defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }

            let query = "Navigation Series"
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(query + "\n")
            let series = app.buttons["Search.result.49000000000000000000000000000000"]
            XCTAssertTrue(series.waitForExistence(timeout: 12))
            series.tap()
            selectSeason("Second Season", replacing: "First Season", in: app)
            let episode = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Episode of Second Season")).firstMatch
            XCTAssertTrue(episode.waitForExistence(timeout: 10))
            for _ in 0 ..< 3 where !episode.isHittable {
                app.swipeUp(velocity: .slow)
            }
            episode.tap()
            let overview = app.staticTexts["Detail.heroOverview"].firstMatch
            XCTAssertTrue(overview.waitForExistence(timeout: 10))
            for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
                rotate(app, to: orientation)
                XCTAssertTrue(overview.waitForExistence(timeout: 5))
                XCTAssertEqual(overview.label, "Navigation episode details for Second Season.")
            }

            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            XCTAssertTrue(episode.waitForExistence(timeout: 10))
            XCTAssertEqual(app.buttons["Series.seasonPicker"].firstMatch.value as? String, "Second Season")
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            XCTAssertTrue(series.waitForExistence(timeout: 10))
            XCTAssertTrue((field.exists && field.value as? String == query) || app.navigationBars[query].exists)
            app.buttons["Search.clearResults"].tap()
            let recent = app.buttons["Search.recent.typed:navigation series"].firstMatch
            XCTAssertTrue(recent.waitForExistence(timeout: 5))
        }

        func testDownloadsKeepsFilterAndSearchAcrossRotation() async throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Uses iPhone toolbar placement") }
            continueAfterFailure = false
            XCUIDevice.shared.orientation = .portrait
            let app = try await launchNavigationFixture(route: "downloaded")
            defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }

            let field = app.searchFields.matching(NSPredicate(format: "placeholderValue == %@", "Search downloads")).firstMatch
            let filters = app.segmentedControls
            XCTAssertTrue(filters.buttons["All"].waitForExistence(timeout: 20))
            for title in ["Movies", "All", "Movies"] {
                let option = filters.buttons[title].firstMatch
                option.tap()
                XCTAssertTrue(option.isSelected)
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                XCTAssertTrue(field.isHittable, "The native Downloads search field must be reachable above the tab bar")
                XCTAssertEqual(field.placeholderValue, "Search downloads")
                let tabBar = app.tabBars.firstMatch
                if tabBar.exists, tabBar.isHittable {
                    XCTAssertFalse(field.frame.intersects(tabBar.frame))
                }
            }
            field.tap()
            field.typeText("Recent")
            if app.keyboards.firstMatch.exists {
                XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
            }
            var query = "Recent"
            for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
                rotate(app, to: orientation)
                XCTAssertTrue(filters.buttons["Movies"].firstMatch.isSelected)
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                XCTAssertTrue(field.isHittable)
                XCTAssertEqual(field.value as? String, query)
                // Continue typing without tapping again to verify keyboard focus survived.
                let suffix = orientation.isLandscape ? "ly" : " Added"
                field.typeText(suffix)
                query += suffix
                XCTAssertEqual(field.value as? String, query)
            }
        }

        func testDownloadsKeyboardSearchReturnsFromManagement() async throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Uses iPhone local search") }
            continueAfterFailure = false
            let app = try await launchNavigationFixture(route: "downloaded")
            defer { app.terminate() }

            let field = app.searchFields.matching(NSPredicate(format: "placeholderValue == %@", "Search downloads")).firstMatch
            let options = app.buttons["Downloads.options"].firstMatch
            XCTAssertTrue(options.waitForExistence(timeout: 20))
            options.tap()
            app.buttons["Manage downloads"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.typeText("Local")
            XCTAssertEqual(field.value as? String, "Local")
            XCTAssertTrue(app.segmentedControls.buttons["All"].exists)
        }

        private func launchNavigationFixture(route: String) async throws -> XCUIApplication {
            let base = try await navigationFixture()
            let app = makeApp()
            app.launchEnvironment["GUS_DEMO_URL"] = base.absoluteString
            app.launchArguments += ["--gus-demo-server", "--gus-disable-cloud-sync", "--gus-intelligence-test-unsupported", "--gus-route", route]
            app.launch()
            return app
        }

        private func selectSeason(_ name: String, replacing previous: String, in app: XCUIApplication) {
            let picker = app.buttons["Series.seasonPicker"].firstMatch
            for _ in 0 ..< 8 where !picker.isHittable {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(picker.isHittable)
            XCTAssertEqual(picker.value as? String, previous)
            picker.tap()
            let option = app.buttons[name].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: picker)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        }

        private func rotate(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
            XCUIDevice.shared.orientation = orientation
            let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let frame = app.frame
                return !frame.isEmpty && (orientation.isLandscape ? frame.width > frame.height : frame.height > frame.width)
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
        }

        func testConnectScreenRendersAtLargestAccessibilityContentSize() {
            let app = makeApp()
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName",
                UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            ]
            app.launch()

            let headline = app.staticTexts["Connect to Jellyfin"].firstMatch
            XCTAssertTrue(headline.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(headline.frame.height, 40)
            capture("connect-verified-ax5-top")
            revealConnect(in: app)
            capture("connect-verified-ax5-action")
        }

        func testConnectScreenRendersWithPseudolocalizationAtLargestAccessibilityContentSize() {
            let app = makeApp()
            app.launchArguments += [
                "-NSDoubleLocalizedStrings",
                "YES",
                "-UIPreferredContentSizeCategoryName",
                UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            ]
            app.launch()

            revealConnect(in: app)
            XCTAssertGreaterThan(connectButton(in: app).label.count, "Connect".count)
            capture("connect-native-double-length-ax5")
        }
    #endif

    #if os(iOS)
        private func revealConnect(in app: XCUIApplication) {
            let button = connectButton(in: app)
            for _ in 0 ..< 8 {
                if button.exists, button.isHittable {
                    break
                }
                app.swipeUp()
            }
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertTrue(button.isHittable)
        }

    #endif

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func makeApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--gus-skip-session-restore"]
        return app
    }

    private func connectButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["ConnectServerView.connectButton"]
    }
}
