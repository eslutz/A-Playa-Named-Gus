#if os(iOS)
    import Foundation
    import UIKit
    import XCTest

    /// Requires the localhost Jellyfin demo and Tests/Fixtures/Servers/discover-fixture-server.py.
    /// All credentials, titles and mutations belong to synthetic loopback fixtures.
    @MainActor
    final class GusSeerrUITests: XCTestCase {
        func testJellyfinSeasonBackRestoresDiscoverBrowsingStack() async throws {
            let app = try await connectedDiscover(demoURL: "http://127.0.0.1:5062")
            defer { app.terminate() }

            let catalog = app.buttons["Seerr.feed.popularTV.showAll"].firstMatch
            reveal(catalog, in: app)
            catalog.tap()
            let show = app.buttons["Seerr.title.tv.950000002"].firstMatch
            XCTAssertTrue(show.waitForExistence(timeout: 12))
            show.tap()
            XCTAssertTrue(app.navigationBars["Gus Fixture Show"].waitForExistence(timeout: 12))
            let season = app.buttons["Seerr.season.2"].firstMatch
            reveal(season, in: app)
            season.tap()
            XCTAssertTrue(app.navigationBars["Season 2"].waitForExistence(timeout: 12))
            openJellyfinMatch(in: app)
            let jellyfinSeason = app.staticTexts["Second Season"].firstMatch
            XCTAssertTrue(jellyfinSeason.waitForExistence(timeout: 12), app.debugDescription)
            capture("issue-83-open-in-gus")
            if UIDevice.current.userInterfaceIdiom == .phone {
                let leading = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.55))
                let trailing = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.55))
                leading.press(forDuration: 0.05, thenDragTo: trailing, withVelocity: .fast, thenHoldForDuration: 0)
            } else {
                app.navigationBars.buttons["BackButton"].firstMatch.tap()
            }
            let returned = app.navigationBars["Season 2"]
            let restored = returned.waitForExistence(timeout: 8)
            capture("issue-83-back")
            XCTAssertTrue(restored, "Back showed \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
            XCTAssertTrue(app.buttons["Open in Gus"].firstMatch.exists)
            goBack(to: "Gus Fixture Show", in: app)
            goBack(to: "Popular TV series", in: app)
            goBack(to: "Discover", in: app)
            if UIDevice.current.userInterfaceIdiom == .phone, app.tabBars.buttons["More"].isSelected {
                goBack(to: "More", in: app)
            }
            finishConnectedSession(app)
        }

        func testJellyfinGenreBackRestoresSeerrCredits() async throws {
            let app = try await connectedDiscover(demoURL: "http://127.0.0.1:5062")
            defer { app.terminate() }
            let catalog = app.buttons["Seerr.feed.popularTV.showAll"].firstMatch
            reveal(catalog, in: app)
            catalog.tap()
            let show = app.buttons["Seerr.title.tv.950000002"].firstMatch
            reveal(show, in: app)
            show.tap()
            let credit = app.buttons["Seerr.credit.950000004"].firstMatch
            reveal(credit, in: app)
            credit.tap()
            let movie = app.buttons["Seerr.title.movie.950000001"].firstMatch
            reveal(movie, in: app)
            movie.tap()
            openJellyfinMatch(in: app)
            XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 12), app.debugDescription)
            let genre = app.buttons["Detail.related.genre:id:49040000000000000000000000000001"].firstMatch
            reveal(genre, in: app)
            genre.tap()
            let related = app.navigationBars["Adventure"]
            XCTAssertTrue(related.waitForExistence(timeout: 10))
            let result = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Local Fixture Movie")).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            related.buttons["BackButton"].tap()
            XCTAssertTrue(genre.waitForExistence(timeout: 10))
            goBack(to: "Gus Fixture Movie", in: app)
            XCTAssertTrue(app.buttons["Open in Gus"].firstMatch.exists)
            goBack(to: "Gus Fixture Actor", in: app)
            XCTAssertTrue(movie.waitForExistence(timeout: 8))
            goBack(to: "Gus Fixture Show", in: app)
            goBack(to: "Popular TV series", in: app)
            goBack(to: "Discover", in: app)
            finishConnectedSession(app)
        }

        func testJellyfinMovieBackRetainsPaginatedDiscoverPosition() async throws {
            let app = try await connectedDiscover(demoURL: "http://127.0.0.1:5062")
            defer { app.terminate() }
            let catalog = app.buttons["Seerr.feed.trending.showAll"].firstMatch
            reveal(catalog, in: app)
            catalog.tap()
            let filters = app.buttons["Filters"].firstMatch
            XCTAssertTrue(filters.waitForExistence(timeout: 10))
            filters.tap()
            let mediaType = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Media type,")).firstMatch
            XCTAssertTrue(mediaType.waitForExistence(timeout: 10))
            mediaType.tap()
            app.buttons["Movies"].firstMatch.tap()
            XCTAssertEqual(mediaType.label, "Media type, Movies")
            app.buttons["Apply"].tap()
            let nextPage = app.buttons["Load more"].firstMatch
            reveal(nextPage, in: app)
            nextPage.tap()
            let movie = app.buttons["Seerr.title.movie.950000019"].firstMatch
            reveal(movie, in: app)
            let position = movie.frame.midY
            movie.tap()
            openJellyfinMatch(in: app)
            XCTAssertTrue(app.buttons["Detail.play"].waitForExistence(timeout: 12), app.debugDescription)
            goBack(to: "Fixture Festival 9", in: app)
            goBack(to: "Trending", in: app)
            XCTAssertTrue(movie.waitForExistence(timeout: 8))
            XCTAssertTrue(movie.isHittable)
            XCTAssertEqual(movie.frame.midY, position, accuracy: 40)
            filters.tap()
            XCTAssertTrue(mediaType.waitForExistence(timeout: 10))
            XCTAssertEqual(mediaType.label, "Media type, Movies")
            app.buttons["Cancel"].tap()
            goBack(to: "Discover", in: app)
            finishConnectedSession(app)
        }

        private func openJellyfinMatch(in app: XCUIApplication) {
            let find = app.buttons["Find in Gus"].firstMatch
            reveal(find, in: app)
            find.tap()
            let open = app.buttons["Open in Gus"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 12))
            open.tap()
        }

        func testDefaultNaturalSearchDeclineUsesSameSeerrQuery() async throws {
            let app = try await prepare(exerciseCloudConsent: true)
            defer { app.terminate() }
            if !app.staticTexts["Connected"].exists || !app.staticTexts["Gus Fixture Manager"].exists {
                connect(app)
            }
            openDiscover(app)
            let field = app.searchFields.firstMatch
            if !field.isHittable {
                app.swipeDown()
            }
            XCTAssertTrue(field.waitForExistence(timeout: 15), app.debugDescription)
            field.tap()
            let title = "Gus Fixture Movie"
            field.typeText("Gus Fixture Mov")
            let completion = app.buttons["Search.suggestion." + title].firstMatch
            XCTAssertTrue(completion.waitForExistence(timeout: 15), app.debugDescription)
            completion.tap()
            XCTAssertEqual(field.value as? String, title)
            XCTAssertFalse(app.staticTexts["Allow Private Cloud Compute?"].exists, app.debugDescription)
            XCTAssertFalse(app.staticTexts["Enable For You?"].exists, app.debugDescription)
            let typedState = try await fixtureState()
            XCTAssertFalse(typedState.events.contains { $0.exactFixtureMovieSearch == true })
            if !app.keyboards.buttons["Search"].firstMatch.isHittable {
                field.tap()
            }
            field.typeText("\n")
            XCTAssertTrue(app.staticTexts["Allow Private Cloud Compute?"].waitForExistence(timeout: 12), app.debugDescription)
            app.buttons["Intelligence.prompt.decline"].tap()
            XCTAssertTrue(app.buttons["Seerr.title.movie.950000001"].waitForExistence(timeout: 15), app.debugDescription)
            let searched = try await fixtureState()
            XCTAssertEqual(searched.events.filter { $0.exactFixtureMovieSearch == true }.count, 1)
            finishConnectedSession(app)
        }

        func testDailyTrendingCarousel() async throws {
            let app = try await connectedDiscover(demoURL: "http://127.0.0.1:5062")
            defer { app.terminate() }
            let carousel = app.descendants(matching: .any).matching(identifier: "Seerr.carousel").firstMatch
            XCTAssertTrue(carousel.waitForExistence(timeout: 10))
            let position = app.descendants(matching: .any)["Seerr.carousel.position"]
            let previous = app.buttons["Seerr.carousel.previous"]
            let next = app.buttons["Seerr.carousel.next"]
            XCTAssertTrue(position.waitForExistence(timeout: 10))
            XCTAssertTrue(previous.isHittable && next.isHittable)
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Seerr.carousel.page.")).firstMatch.exists)
            let pause = app.buttons["Seerr.carousel.pause"].firstMatch
            let initial = try XCTUnwrap((position.value as? String)?.split(separator: " ").dropFirst().first.flatMap { Int($0) })
            if pause.exists {
                waitForPage(initial % 8 + 1, position: position, timeout: 20)
                pause.tap()
                XCTAssertEqual(pause.label, "Play slideshow")
            }
            var page = try XCTUnwrap((position.value as? String)?.split(separator: " ").dropFirst().first.flatMap { Int($0) })
            while page > 1 {
                previous.tap()
                page -= 1
                waitForPage(page, position: position)
            }
            previous.tap()
            waitForPage(8, position: position)
            next.tap()
            waitForPage(1, position: position)
            carousel.swipeLeft()
            waitForPage(2, position: position)
            let card = featuredTitle(in: app)
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            let selectedName = card.label.components(separatedBy: ", ").dropLast().joined(separator: ", ")
            XCTAssertFalse(selectedName.isEmpty)
            waitForCenteredCard(selectedName, in: carousel, app: app)
            capture("seerr-trending-carousel")
            carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(app.navigationBars[selectedName].waitForExistence(timeout: 12))
            goBack(to: "Discover", in: app)
            finishConnectedSession(app)
        }

        func testTitleBlocklistConfirmationAndCancellation() async throws {
            let app = try await connectedDiscover(demoURL: "http://127.0.0.1:5062", manageBlocklist: true)
            defer { app.terminate() }
            let menu = openFixtureMovieMenu(in: app)
            let add = app.buttons["Add to blocklist"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 5))
            add.tap()
            let block = app.buttons["Block Gus Fixture Movie"].firstMatch
            XCTAssertTrue(block.waitForExistence(timeout: 5))
            let cancel = app.buttons["Cancel"].firstMatch
            if cancel.exists {
                cancel.tap()
            } else {
                // A regular-width native popover dismisses when tapped outside its bounds.
                app.navigationBars["Gus Fixture Movie"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
            }
            XCTAssertTrue(block.waitForNonExistence(timeout: 5))
            let cancelled = try await fixtureState()
            XCTAssertFalse(cancelled.blockedMovie)
            XCTAssertFalse(cancelled.events.contains { $0.method == "POST" && $0.path == "/api/v1/blocklist" })

            menu.tap()
            add.tap()
            XCTAssertTrue(block.waitForExistence(timeout: 5))
            block.tap()
            XCTAssertTrue(menu.waitForNonExistence(timeout: 15), app.debugDescription)
            let confirmed = try await fixtureState()
            XCTAssertTrue(confirmed.blockedMovie)
            XCTAssertEqual(confirmed.events.filter { $0.method == "POST" && $0.path == "/api/v1/blocklist" }.count, 1)
            finishConnectedSession(app)
        }

        func testTitleBlocklistMenuRequiresPermission() async throws {
            let app = try await connectedDiscover(demoURL: "http://127.0.0.1:5062")
            defer { app.terminate() }
            _ = openFixtureMovieMenu(in: app)
            XCTAssertTrue(app.buttons["Open in Seerr"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Add to blocklist"].exists)
            finishConnectedSession(app)
        }

        private func openFixtureMovieMenu(in app: XCUIApplication) -> XCUIElement {
            let movie = app.buttons["Seerr.title.movie.950000001"].firstMatch
            reveal(movie, in: app)
            movie.tap()
            XCTAssertTrue(app.navigationBars["Gus Fixture Movie"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["Add to blocklist"].exists)
            let menu = app.buttons["Seerr.title.more"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            return menu
        }

        func testRequestAndRequestSeasonsUsePrimaryActions() async throws {
            let app = try await connectedDiscover(appearance: "dark")
            defer { app.terminate() }
            checkRequestButtons(in: app, expectedSize: nil, appearance: "dark")
            finishConnectedSession(app)
        }

        func testPaleCustomAccentOnPlayReadAndRequest() async throws {
            guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Compares primary actions at one iPhone width") }
            continueAfterFailure = false
            XCUIDevice.shared.orientation = .portrait
            let accent = "E8F1C1"
            var expectedSize: CGSize?
            for (port, id, label) in [
                (5061, "47000000000000000000000000000002", "Play"),
                (5058, "42000000000000000000000000000004", "Read"),
            ] {
                let app = XCUIApplication()
                app.terminate()
                app.launchEnvironment["GUS_DEMO_URL"] = "http://127.0.0.1:" + String(port)
                app.launchArguments = [
                    "--gus-skip-session-restore", "--gus-demo-server", "--gus-disable-cloud-sync", "--gus-route", "item/" + id,
                    "-dev.ericslutz.gus.appearance", "dark", "-dev.ericslutz.gus.contentRatingLimit", "off",
                    "-gusTheme", "custom", "-gusCustomAccent", accent,
                ]
                app.launch()
                let button = app.buttons[label == "Play" ? "Detail.play" : label].firstMatch
                XCTAssertTrue(button.waitForExistence(timeout: 25))
                XCTAssertEqual(button.label, label)
                if let expectedSize {
                    XCTAssertEqual(button.frame.width, expectedSize.width, accuracy: 0.01)
                    XCTAssertEqual(button.frame.height, expectedSize.height, accuracy: 0.01)
                }
                expectedSize = button.frame.size
                capture("pale-" + label + "-detail")
                capture("pale-" + label, element: button)
                app.terminate()
            }
            let app = try await connectedDiscover(appearance: "dark", customAccent: accent)
            defer { app.terminate() }
            checkRequestButtons(in: app, expectedSize: expectedSize, appearance: "custom")
            finishConnectedSession(app)
        }

        private func checkRequestButtons(in app: XCUIApplication, expectedSize: CGSize?, appearance: String) {
            var movieSize = expectedSize
            for (feed, id, title, label) in [
                ("popularMovies", "movie.950000001", "Popular movies", "Request"),
                ("popularTV", "tv.950000002", "Popular TV series", "Request seasons"),
            ] {
                let all = app.buttons["Seerr.feed." + feed + ".showAll"].firstMatch
                reveal(all, in: app)
                all.tap()
                let row = app.buttons["Seerr.title." + id].firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 15))
                row.tap()
                let request = app.buttons["Seerr.request"].firstMatch
                reveal(request, in: app)
                XCTAssertEqual(request.label, label)
                XCTAssertGreaterThanOrEqual(request.frame.height, 44)
                if let movieSize {
                    XCTAssertEqual(request.frame.width, movieSize.width, accuracy: 0.01)
                    XCTAssertEqual(request.frame.height, movieSize.height, accuracy: 0.01)
                } else {
                    movieSize = request.frame.size
                }
                capture("seerr-" + feed + "-primary-" + appearance)
                if expectedSize != nil {
                    capture("pale-" + label, element: request)
                }
                goBack(to: title, in: app)
                goBack(to: "Discover", in: app)
            }
        }

        func testPopularSimilarAndCategoryDestinations() async throws {
            let app = try await connectedDiscover()
            defer { app.terminate() }

            for (feed, id, name, relatedID) in [
                ("popularMovies", "movie.950000001", "Gus Fixture Movie", "movie.950000013"),
                ("popularTV", "tv.950000002", "Gus Fixture Show", "tv.950000014"),
            ] {
                let seeAll = app.buttons["Seerr.feed." + feed + ".showAll"].firstMatch
                reveal(seeAll, in: app)
                seeAll.tap()
                let row = app.buttons["Seerr.title." + id].firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 12))
                XCTAssertFalse(app.staticTexts["Availability unknown"].exists)
                row.tap()
                XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 12))
                let similar = app.buttons["Seerr.similar.seeAll"].firstMatch
                reveal(similar, in: app)
                similar.tap()
                let related = app.buttons["Seerr.title." + relatedID].firstMatch
                XCTAssertTrue(related.waitForExistence(timeout: 12))
                related.tap()
                XCTAssertTrue(app.navigationBars[feed == "popularMovies" ? "Fixture Festival 3" : "Fixture Festival 4"].waitForExistence(timeout: 12))
                let movie = feed == "popularMovies"
                for parent in [movie ? "Similar movies" : "Similar series", name, movie ? "Popular movies" : "Popular TV series", "Discover"] {
                    goBack(to: parent, in: app)
                }
            }

            // Walk the server's shelf order from the top again.
            let previousPage = app.buttons["Seerr.carousel.previous"]
            for _ in 0 ..< 8 where !previousPage.isHittable {
                app.swipeDown()
            }
            for (category, titleID) in [
                ("movieGenres.28", "movie.950000001"), ("studios.2", "movie.950000001"),
                ("tvGenres.10759", "tv.950000002"), ("networks.213", "tv.950000002"),
            ] {
                let link = app.buttons["Seerr.category." + category].firstMatch
                reveal(link, in: app)
                link.tap()
                XCTAssertTrue(app.buttons["Seerr.title." + titleID].firstMatch.waitForExistence(timeout: 12))
                goBack(to: "Discover", in: app)
            }
            finishConnectedSession(app)
        }

        private func connectedDiscover(appearance: String? = nil, customAccent: String? = nil, demoURL: String? = nil, manageBlocklist: Bool = false) async throws -> XCUIApplication {
            let app = try await prepare(appearance: appearance, customAccent: customAccent, demoURL: demoURL, manageBlocklist: manageBlocklist)
            executionTimeAllowance = 540
            if !app.staticTexts["Connected"].exists || !app.staticTexts["Gus Fixture Manager"].exists {
                connect(app)
            }
            openDiscover(app)
            return app
        }

        private func finishConnectedSession(_ app: XCUIApplication) {
            app.terminate()
            app.launch()
            openIntegration(app)
            disconnect(app)
        }

        private func featuredTitle(in app: XCUIApplication) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Seerr.hero.")).firstMatch
        }

        private func waitForPage(_ page: Int, position: XCUIElement, timeout: TimeInterval = 10) {
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Page \(page) of 8"), object: position)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: timeout), .completed)
        }

        private func waitForCenteredCard(_ title: String, in carousel: XCUIElement, app: XCUIApplication) {
            let card = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "Seerr.hero.", title + ","
            )).firstMatch
            let aligned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                card.exists && abs(card.frame.midX - carousel.frame.midX) < 3
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [aligned], timeout: 10), .completed)
        }

        private func goBack(to title: String, in app: XCUIApplication) {
            let namedBack = app.navigationBars.buttons[title].firstMatch
            if namedBack.exists, namedBack.isHittable {
                namedBack.tap()
            } else {
                app.navigationBars.allElementsBoundByIndex.last?.buttons.element(boundBy: 0).tap()
            }
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8))
        }

        func testConnectPersistRequestHistoryAndCancel() async throws {
            let app = try await prepare()
            defer { app.terminate() }
            connect(app)
            openDiscover(app)
            capture("seerr-connected-catalog")
            openMovieReview(app)
            submit(app)
            assertPendingConfirmation(app)
            assertIPadActionSize(app.buttons["View my requests"].firstMatch)
            capture("seerr-movie-pending")
            app.buttons["View my requests"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["My requests"].waitForExistence(timeout: 10))
            capture("seerr-confirmation-history")
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCTAssertTrue(app.sidebarToggle.exists)
                XCTAssertFalse(app.buttons["Close"].exists)
            } else {
                app.navigationBars["My requests"].buttons.firstMatch.tap()
                app.buttons["Close"].firstMatch.tap()
            }

            // A new app process must restore the cookie without another login.
            app.terminate()
            app.launch()
            openIntegration(app)
            XCTAssertTrue(app.staticTexts["Connected"].waitForExistence(timeout: 20))
            var state = try await fixtureState()
            XCTAssertEqual(state.events.filter { $0.method == "POST" && $0.path == "/api/v1/auth/local" }.count, 1)
            XCTAssertEqual(requestPosts(state), 1)
            XCTAssertEqual(state.requests.count, 1)

            openDiscover(app)
            openHistory(app)
            openRequestRow(app)
            XCTAssertTrue(app.staticTexts["Media availability"].waitForExistence(timeout: 10))
            assertMetadataValue("Requested by", contains: "Gus Fixture Manager", in: app)
            let cancel = app.buttons["Cancel my request"].firstMatch
            reveal(cancel, in: app)
            cancel.tap()
            confirm("Cancel my request", in: app)
            XCTAssertTrue(app.staticTexts["Request removed"].waitForExistence(timeout: 15))
            capture("seerr-own-request-removed")
            state = try await fixtureState()
            XCTAssertTrue(state.requests.isEmpty)
            XCTAssertEqual(state.events.filter { $0.method == "DELETE" && $0.path == "/api/v1/request/1" }.count, 1)
            XCTAssertEqual(requestPosts(state), 1)
            assertEmptyHistory("My requests", in: app)
            capture("seerr-own-history-refreshed-empty")
            // Leave the dedicated demo account disconnected from the temporary fixture.
            app.terminate()
            app.launch()
            openIntegration(app)
            disconnect(app)
        }

        func testLostSubmissionResponseReadsBackWithoutDuplicatePost() async throws {
            let app = try await prepare(uncertainNext: true)
            defer { app.terminate() }
            connect(app)
            openDiscover(app)
            openMovieReview(app)
            submit(app)
            XCTAssertTrue(app.staticTexts["Check request before retrying"].waitForExistence(timeout: 20))
            XCTAssertFalse(app.buttons["Seerr.submitRequest"].exists)
            var state = try await fixtureState()
            XCTAssertEqual(state.requests.count, 1, "The fixture committed before returning HTTP 500")
            XCTAssertEqual(requestPosts(state), 1)
            capture("seerr-uncertain-submission")

            let check = app.buttons["Check request"].firstMatch
            reveal(check, in: app)
            check.tap()
            assertPendingConfirmation(app)
            capture("seerr-uncertain-readback-confirmed")
            state = try await fixtureState()
            XCTAssertEqual(state.requests.count, 1)
            XCTAssertEqual(state.requests.first?.status, 1)
            XCTAssertEqual(requestPosts(state), 1, "Readback must not repeat the create request")
        }

        func testManagerReviewsPendingRequestBeforeApproval() async throws {
            let app = try await prepare()
            defer { app.terminate() }
            connect(app)
            openDiscover(app)
            openMovieReview(app)
            submit(app)
            assertPendingConfirmation(app)
            app.buttons["Close"].firstMatch.tap()
            backToDiscover(app)
            let menu = app.buttons["Seerr.menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            let manage = app.buttons["Manage requests"].firstMatch
            XCTAssertTrue(manage.waitForExistence(timeout: 5))
            manage.tap()
            XCTAssertTrue(app.navigationBars["Manage requests"].waitForExistence(timeout: 10))
            openRequestRow(app)
            assertMetadataValue("Request", contains: "Pending approval", in: app)
            let approve = app.buttons["Approve request"].firstMatch
            reveal(approve, in: app)
            capture("seerr-manager-request-review")
            approve.tap()
            confirm("Approve request", in: app)
            XCTAssertTrue(app.staticTexts["Seerr confirmed this request is approved."].waitForExistence(timeout: 15))
            capture("seerr-manager-approved-readback")
            let state = try await fixtureState()
            XCTAssertEqual(state.requests.first?.status, 2)
            XCTAssertEqual(state.events.filter { $0.method == "POST" && $0.path == "/api/v1/request/1/approve" }.count, 1)
            XCTAssertEqual(requestPosts(state), 1)
            assertEmptyHistory("Manage requests", in: app)
            capture("seerr-pending-manager-history-refreshed-empty")
        }

        private func prepare(uncertainNext: Bool = false, appearance: String? = nil, customAccent: String? = nil, exerciseCloudConsent: Bool = false, demoURL: String? = nil, manageBlocklist: Bool = false) async throws -> XCUIApplication {
            continueAfterFailure = false
            executionTimeAllowance = 240
            let app = XCUIApplication()
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
            let health = try JSONDecoder().decode(FixtureHealth.self, from: await fixtureData("/__fixture/health"))
            XCTAssertEqual(health.fixture, "gus-discover")
            let reset = try JSONEncoder().encode(FixtureReset(uncertainNext: uncertainNext, playableMatches: demoURL != nil, manageBlocklist: manageBlocklist))
            _ = try await fixtureData("/__fixture/reset", method: "POST", body: reset)
            app.launchArguments = [
                "--gus-skip-session-restore", "--gus-demo-server", "--gus-disable-cloud-sync", "--gus-route", "settings",
                "-dev.ericslutz.gus.contentRatingLimit", "off",
                "-dev.ericslutz.gus.contentRatingHideUnrated", "NO",
            ]
            if let appearance {
                app.launchArguments += ["-dev.ericslutz.gus.appearance", appearance]
            }
            if let customAccent {
                app.launchArguments += ["-gusTheme", "custom", "-gusCustomAccent", customAccent]
            }
            if exerciseCloudConsent {
                app.launchArguments += ["--gus-intelligence-test-cloud", "--gus-intelligence-test-suite", "gus.ui." + UUID().uuidString]
            }
            if let demoURL {
                app.launchEnvironment["GUS_DEMO_URL"] = demoURL
                app.launchArguments += ["--gus-intelligence-test-unsupported"]
            }
            app.launch()
            let decline = app.buttons["Intelligence.prompt.decline"]
            if exerciseCloudConsent {
                XCTAssertTrue(app.staticTexts["Enable For You?"].waitForExistence(timeout: 25))
                decline.tap()
            } else if decline.waitForExistence(timeout: 3) {
                decline.tap()
            }
            openIntegration(app)
            return app
        }

        private func disconnect(_ app: XCUIApplication) {
            let button = app.buttons["Disconnect this device"].firstMatch
            reveal(button, in: app)
            button.tap()
            confirm("Disconnect", in: app)
            XCTAssertTrue(app.buttons["Connect to Seerr"].firstMatch.waitForExistence(timeout: 10))
        }

        private func openIntegration(_ app: XCUIApplication) {
            if !app.navigationBars["Settings"].waitForExistence(timeout: 20) {
                XCTAssertTrue(selectSidebarSection("Settings", in: app))
            }
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
            let integration = app.buttons["Seerr"].firstMatch
            reveal(integration, in: app)
            integration.tap()
            XCTAssertTrue(app.navigationBars["Discover settings"].waitForExistence(timeout: 10))
        }

        private func assertIPadActionSize(_ button: XCUIElement) {
            guard UIDevice.current.userInterfaceIdiom == .pad else { return }
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertLessThanOrEqual(button.frame.height, 64, "Large native actions must not add a second tall label inset")
        }

        private func connect(_ app: XCUIApplication) {
            // Keychain entries outlive app processes and test cases. Reset the
            // connection through its public UI rather than relying on install state.
            let disconnect = app.buttons["Disconnect this device"].firstMatch
            if disconnect.waitForExistence(timeout: 2) {
                reveal(disconnect, in: app)
                disconnect.tap()
                confirm("Disconnect", in: app)
            }
            let visibility = app.switches["Show Discover"].firstMatch
            if visibility.exists, visibility.value as? String == "0" {
                reveal(visibility, in: app)
                visibility.tap()
            }
            let connect = app.buttons["Connect to Seerr"].firstMatch
            reveal(connect, in: app)
            connect.tap()
            let address = app.textFields["Seerr.serverURL"]
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            capture("seerr-connect")
            address.tap()
            address.typeText("http://127.0.0.1:5056")
            let next = app.buttons["Seerr.continue"].firstMatch
            reveal(next, in: app)
            next.tap()
            let username = app.textFields["Seerr.username"]
            XCTAssertTrue(username.waitForExistence(timeout: 15))
            assertIPadActionSize(app.buttons["Seerr.signIn"].firstMatch)
            capture("seerr-sign-in")
            username.tap()
            username.typeText("fixture@example.invalid")
            XCTAssertEqual(username.value as? String, "fixture@example.invalid")
            let password = app.secureTextFields["Seerr.password"]
            XCTAssertTrue(password.exists)
            // The iPad sign-in sheet moves as the email keyboard appears. Resolve the
            // current field position again if the first tap leaves focus in the email field.
            let fieldOffset = CGVector(dx: 0.15, dy: 0.5)
            password.coordinate(withNormalizedOffset: fieldOffset).tap()
            if !password.wait(for: \.hasFocus, toEqual: true, timeout: 2) {
                password.coordinate(withNormalizedOffset: fieldOffset).tap()
            }
            password.typeText("gus-fixture-only")
            let signIn = app.buttons["Seerr.signIn"].firstMatch
            if signIn.isHittable {
                signIn.tap()
            } else {
                password.typeText("\n")
            }
            XCTAssertTrue(app.staticTexts["Connected"].waitForExistence(timeout: 20))
        }

        private func openDiscover(_ app: XCUIApplication) {
            let tab = app.tabBars.buttons["Discover"]
            if tab.exists {
                tab.tap()
            } else if selectSidebarSection("Discover", in: app) {
                // Regular-width iPad uses the native split-view sidebar.
            } else {
                if app.navigationBars["Discover settings"].exists {
                    let back = app.navigationBars.buttons["Settings"].firstMatch
                    XCTAssertTrue(back.waitForExistence(timeout: 5))
                    back.tap()
                }
                XCTAssertTrue(app.openMoreIndex())
                let discover = app.buttons["Discover"].firstMatch
                reveal(discover, in: app)
                discover.tap()
            }
            XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 10))
            XCTAssertTrue(featuredTitle(in: app).waitForExistence(timeout: 20))
        }

        private func selectSidebarSection(_ title: String, in app: XCUIApplication) -> Bool {
            guard !app.tabBars.firstMatch.exists else { return false }
            let collection = app.collectionViews["Sidebar"].firstMatch
            let table = app.tables["Sidebar"].firstMatch
            if !collection.exists, !table.exists {
                let toggle = app.buttons.matching(NSPredicate(format: "label IN %@", ["Show sidebar", "Toggle Sidebar", "Sidebar"])).firstMatch
                if toggle.exists, toggle.isHittable {
                    toggle.tap()
                }
            }
            let sidebar = collection.waitForExistence(timeout: 2) ? collection : table
            if sidebar.exists {
                let row = sidebar.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
                for _ in 0 ..< 10 {
                    if row.exists, row.isHittable {
                        row.tap(); return true
                    }
                    sidebar.swipeUp()
                }
            }
            // Some OS versions expose sidebar List rows without a named container.
            let cell = app.cells[title].firstMatch
            if cell.exists, cell.isHittable {
                cell.tap(); return true
            }
            let labelledCell = app.cells.containing(.staticText, identifier: title).firstMatch
            if labelledCell.exists, labelledCell.isHittable {
                labelledCell.tap(); return true
            }
            return false
        }

        private func assertMetadataValue(_ label: String, contains value: String, in app: XCUIApplication) {
            let labelled = app.cells.containing(.staticText, identifier: label).firstMatch
            let merged = app.cells.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            let row = labelled.exists ? labelled : merged.exists ? merged : labelled
            reveal(row, in: app)
            let matchingValue = row.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
            XCTAssertTrue(row.label.contains(value) || matchingValue.waitForExistence(timeout: 2), "Request metadata row must contain its server-provided value")
        }

        private func openMovieReview(_ app: XCUIApplication) {
            let title = app.buttons["Seerr.title.movie.950000001"].firstMatch
            reveal(title, in: app)
            title.tap()
            XCTAssertTrue(app.navigationBars["Gus Fixture Movie"].waitForExistence(timeout: 15))
            let request = app.buttons["Request"].firstMatch
            reveal(request, in: app)
            request.tap()
            XCTAssertTrue(app.navigationBars["Review request"].waitForExistence(timeout: 10))
        }

        private func submit(_ app: XCUIApplication) {
            let submit = app.buttons["Seerr.submitRequest"].firstMatch
            // iPad presents the grouped Form in a scrollable sheet; its final
            // action is not materialized until that section enters the viewport.
            reveal(submit, in: app)
            XCTAssertTrue(submit.waitForExistence(timeout: 20))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: submit)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
            submit.tap()
        }

        private func assertPendingConfirmation(_ app: XCUIApplication) {
            XCTAssertTrue(app.staticTexts["Request submitted"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.staticTexts["Pending approval"].exists)
        }

        private func backToDiscover(_ app: XCUIApplication) {
            let back = app.navigationBars.buttons["Discover"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 10))
            back.tap()
            XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 10))
        }

        private func openHistory(_ app: XCUIApplication) {
            let menu = app.buttons["Seerr.menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            let history = app.buttons["My requests"].firstMatch
            XCTAssertFalse(history.exists, "Discover shows My Requests only inside its menu")
            menu.tap()
            XCTAssertTrue(history.waitForExistence(timeout: 10))
            history.tap()
            XCTAssertTrue(app.navigationBars["My requests"].waitForExistence(timeout: 10))
        }

        private func assertEmptyHistory(_ title: String, in app: XCUIApplication) {
            let back = app.navigationBars.buttons[title].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 10))
            back.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["No requests"].waitForExistence(timeout: 15))
        }

        private func openRequestRow(_ app: XCUIApplication) {
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Gus Fixture Movie")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            reveal(row, in: app)
            row.tap()
            XCTAssertTrue(app.navigationBars["Gus Fixture Movie"].waitForExistence(timeout: 15))
        }

        private func confirm(_ title: String, in app: XCUIApplication) {
            let sheet = app.sheets.buttons[title].firstMatch
            if sheet.waitForExistence(timeout: 3) {
                sheet.tap()
            } else if app.alerts.buttons[title].firstMatch.exists {
                app.alerts.buttons[title].firstMatch.tap()
            } else {
                let matches = app.buttons.matching(identifier: title).allElementsBoundByIndex.filter(\.isHittable)
                guard let button = matches.last else { XCTFail("Missing native confirmation action: " + title); return }
                button.tap()
            }
        }

        private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
            _ = element.waitForExistence(timeout: 2)
            for _ in 0 ..< 10 {
                if element.exists, element.isHittable {
                    break
                }
                app.swipeUp()
            }
            XCTAssertTrue(element.exists)
            XCTAssertTrue(element.isHittable)
        }

        private func capture(_ name: String, element: XCUIElement? = nil) {
            let image = XCTAttachment(screenshot: element?.screenshot() ?? XCUIScreen.main.screenshot())
            image.name = "design-" + name; image.lifetime = .keepAlways; add(image)
        }

        private func requestPosts(_ state: FixtureState) -> Int {
            state.events.filter { $0.method == "POST" && $0.path == "/api/v1/request" }.count
        }

        private func fixtureState() async throws -> FixtureState {
            try JSONDecoder().decode(FixtureState.self, from: await fixtureData("/__fixture/state"))
        }

        private func fixtureData(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:5056" + path))
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.httpBody = body
            request.timeoutInterval = 10
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(http.statusCode, 200, "The loopback Seerr fixture must be running")
            return data
        }
    }

    private struct FixtureHealth: Decodable { let fixture: String }
    private struct FixtureReset: Encodable {
        let uncertainNext: Bool
        let playableMatches: Bool
        let manageBlocklist: Bool
    }

    private struct FixtureState: Decodable {
        let requests: [FixtureRequest]
        let events: [FixtureEvent]
        let blockedMovie: Bool
    }

    private struct FixtureRequest: Decodable { let id: Int; let status: Int }
    private struct FixtureEvent: Decodable {
        let method: String
        let path: String
        let exactFixtureMovieSearch: Bool?
    }
#elseif os(macOS)
    import XCTest

    @MainActor final class GusMacSeerrUITests: XCTestCase {
        func testDiscoverConnectSheetShowsAddressAndContinueTogether() {
            continueAfterFailure = false
            let app = XCUIApplication()
            app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "--gus-skip-session-restore", "--gus-debug-preview-session", "--gus-disable-cloud-sync"]
            app.launch()
            defer { app.terminate() }

            let invitation = app.buttons["Intelligence.prompt.decline"]
            if invitation.waitForExistence(timeout: 5) {
                invitation.click()
                XCTAssertTrue(invitation.waitForNonExistence(timeout: 5))
            }
            let discover = app.descendants(matching: .any).matching(identifier: "Discover").firstMatch
            XCTAssertTrue(discover.waitForExistence(timeout: 20))
            discover.click()
            let connect = app.buttons["Seerr.connect"]
            XCTAssertTrue(connect.waitForExistence(timeout: 10))
            let hide = app.descendants(matching: .any).matching(identifier: "Hide menu item").firstMatch
            XCTAssertTrue(hide.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(hide.frame.minY, connect.frame.maxY)
            connect.click()

            let sheet = app.sheets.firstMatch
            let address = sheet.textFields["Seerr.serverURL"]
            let next = sheet.buttons["Seerr.continue"]
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            XCTAssertTrue(address.isHittable)
            address.click()
            address.typeText("http://127.0.0.1:5056")
            XCTAssertTrue(next.isHittable)
            let viewport = sheet.scrollViews.firstMatch.frame
            XCTAssertTrue(viewport.contains(address.frame))
            XCTAssertTrue(viewport.contains(next.frame))
        }
    }
#endif
