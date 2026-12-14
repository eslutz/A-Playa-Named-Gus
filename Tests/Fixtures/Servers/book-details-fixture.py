#!/usr/bin/env python3
"""Loopback Jellyfin fixture for GusBookDetailUITests. No external requests."""

import argparse
import base64
import json
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Event, Lock
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

USER = {"Id": "11111111111111111111111111111111", "Name": "Book Fixture"}
SERVER = "77777777777777777777777777777777"
BOOK = {
    "Id": "42000000000000000000000000000001", "Type": "Book",
    "Name": "Fixture Printed Book", "ProductionYear": 2024, "CanDownload": True,
    "Overview": ("First printed paragraph. The station librarian finds a book due back a century earlier. "
                 "Its notes send her through the closed wing, where every shelf holds a different account "
                 "of the same voyage. She must discover which account the missing reader wanted her to find."
                 "<p>Each map describes a different route.</p><p>One page bears the seal of her own library.</p>"
                 "\\n\\nSecond printed paragraph."),
    "RunTimeTicks": 10000000, "UserData": {"PlaybackPositionTicks": 2500000, "PlayedPercentage": 25},
    "Genres": ["Fantasy", "Adventure"],
    "Studios": [{"Name": "Fixture Studio"}],
    "People": [{"Name": "Fixture Author", "Type": "Author"}, {"Name": "Fixture Illustrator", "Type": "Illustrator"}],
}
AUDIOBOOK = {
    "Id": "42000000000000000000000000000002", "Type": "AudioBook",
    "Name": "Fixture Audiobook", "ProductionYear": 2025,
    "Overview": ("A spoken opening. A radio operator hears a familiar voice on a silent channel. "
                 "As she follows the signal along the coast, the story unfolds through recordings, "
                 "letters and fragments of the last broadcast from the island lighthouse."
                 "<p>She follows the boats inland.</p><p>The final tape names the keeper.</p>"
                 "\\n\\nA second paragraph."),
    "RunTimeTicks": 72000000000, "UserData": {"PlaybackPositionTicks": 18000000000, "PlayedPercentage": 25},
    "Genres": ["Movie, TV & Video Game Tie-Ins, Adventure, Contemporary Fantasy"],
    "People": [{"Name": "Fixture Author", "Type": "Author"}, {"Name": "Fixture Reader", "Type": "Narrator"}],
}


def volume(template, number, title, index):
    return {**template, "Id": f"4200000000000000000000000000{number:04d}",
            "Name": title, "SeriesName": "Fixture Saga", "IndexNumber": index,
            "Overview": "A short synopsis.", "UserData": {"Played": False}}


ITEMS = [BOOK, AUDIOBOOK, volume(BOOK, 3, "Second Volume", 2),
         volume(BOOK, 4, "First Volume", 1), volume(AUDIOBOOK, 5, "Spoken Volume", 1)]


class Handler(BaseHTTPRequestHandler):
    user = USER
    server_id = SERVER
    version = "10.11.11"
    items = ITEMS
    book_status_lock = Lock()

    def update_book_status(self, item_id, *, position=None, played=None):
        with self.book_status_lock:
            item = next((item for item in self.items if item["Id"] == item_id), None)
            if item is None:
                return self.respond({}, 404)
            data = item.setdefault("UserData", {})
            if position is not None:
                data["PlaybackPositionTicks"] = position
                if item.get("RunTimeTicks"):
                    data["PlayedPercentage"] = 100 * position / item["RunTimeTicks"]
            if played is not None:
                data["Played"] = played
            return self.respond(dict(data))

    def respond(self, response, status=200):
        data = b"" if status == 204 else json.dumps(response).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        if self.path == "/Users/AuthenticateByName":
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            self.respond({"User": self.user, "AccessToken": "gus-book-fixture", "ServerId": self.server_id})
        else:
            parts = urlsplit(self.path).path.strip("/").split("/")
            if len(parts) == 3 and parts[0] == "UserItems" and parts[2] == "UserData":
                body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or "{}")
                return self.update_book_status(parts[1], position=body.get("PlaybackPositionTicks"))
            if len(parts) == 2 and parts[0] == "UserPlayedItems":
                return self.update_book_status(parts[1], played=True)
            self.respond({}, 404)

    def do_DELETE(self):
        parts = urlsplit(self.path).path.strip("/").split("/")
        if len(parts) == 2 and parts[0] == "UserPlayedItems":
            return self.update_book_status(parts[1], played=False)
        self.respond({}, 404)

    def do_GET(self):
        url = urlsplit(self.path)
        path = url.path
        query = {key.lower(): values for key, values in parse_qs(url.query).items()}
        if path == "/health":
            self.respond({"fixture": "gus-book-details"})
        elif path.endswith("/Download"):
            book = next((item for item in self.items if item["Type"] == "Book" and path == "/Items/" + item["Id"] + "/Download"), None)
            if not book:
                return self.respond({}, 404)
            if "gus-book-fixture" not in self.headers.get("Authorization", "") or "api_key" in query:
                return self.respond({}, 401)
            # Original, valid EPUB bytes. The real server sends a filename with Content-Disposition.
            data = (Path(__file__).resolve().parents[3] / "Tests/APlayaNamedGusTests/Fixtures/ReaderOwnership.epub").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "application/epub+zip")
            self.send_header("Content-Disposition", 'attachment; filename="Fixture original edition.epub"')
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        elif path == "/System/Info/Public":
            self.respond({"Id": self.server_id, "ServerName": "Book Fixture", "Version": self.version})
        elif path in ("/Users/Me", "/Users/" + self.user["Id"]):
            self.respond(self.user)
        elif path == "/UserViews" or path.endswith("/Views"):
            self.respond({"Items": [{"Id": "42000000000000000000000000000000", "Name": "Mixed Library", "Type": "CollectionFolder", "CollectionType": "books"}], "TotalRecordCount": 1})
        elif path.endswith("/Latest"):
            self.respond(self.items)
        elif path.endswith("/SpecialFeatures"):
            self.respond([])
        elif path.endswith(("/Items", "/Resume", "/NextUp", "/Similar", "/AdditionalParts")):
            kinds = [kind for value in query.get("includeitemtypes", []) for kind in value.split(",")]
            items = [item for item in self.items if item["Type"] in kinds]
            if not kinds and query.get("parentid") == ["42000000000000000000000000000000"]:
                items = self.items
            limit = int(query.get("limit", ["60"])[0])
            offset = int(query.get("startindex", ["0"])[0])
            self.respond({"Items": items[offset:offset + limit], "TotalRecordCount": len(items), "StartIndex": offset})
        else:
            item = next((item for item in self.items if path.endswith("/Items/" + item["Id"])), None)
            self.respond(item or {}, 200 if item else 404)


class AdminHandler(Handler):
    """Disposable series-edit account. Each sign-in begins with the original catalog."""
    user = {**USER, "Policy": {"IsAdministrator": True, "AuthenticationProviderId": "fixture",
                               "PasswordResetProviderId": "fixture"}}
    server_id = "88888888888888888888888888888888"
    version = "12.4.0"
    collections = {}

    def do_GET(self):
        url = urlsplit(self.path)
        query = {k.lower(): v for k, v in parse_qs(url.query).items()}
        if url.path == "/UserViews" or url.path.endswith("/Views"):
            views = [
                {"Id": "42000000000000000000000000000000", "Name": "Mixed Library", "CollectionType": "books"},
                {"Id": "43000000000000000000000000000000", "Name": "Movie Library", "CollectionType": "movies"},
                {"Id": "44000000000000000000000000000000", "Name": "Collections", "CollectionType": "boxsets"},
            ]
            return self.respond({"Items": [{**view, "Type": "CollectionFolder"} for view in views],
                                 "TotalRecordCount": len(views)})
        collection_id = url.path.rsplit("/", 1)[-1].replace("-", "")
        if "/Items/" in url.path and collection_id in self.collections:
            return self.respond(self.collections[collection_id][0])
        if url.path.endswith("/Items"):
            parent = query.get("parentid", [""])[0].replace("-", "")
            if "BoxSet" in query.get("includeitemtypes", []):
                items = [header for header, _ in self.collections.values()]
            elif parent in self.collections:
                members = self.collections[parent][1]
                items = [item for item in self.items if item["Id"] in members]
            else:
                return super().do_GET()
            offset = int(query.get("startindex", ["0"])[0])
            limit = int(query.get("limit", ["60"])[0])
            return self.respond({"Items": items[offset:offset + limit], "TotalRecordCount": len(items)})
        super().do_GET()

    def do_POST(self):
        url = urlsplit(self.path)
        path = url.path
        if path == "/Users/AuthenticateByName":
            type(self).items = [dict(item) for item in ITEMS]
            empty_id = "44000000000000000000000000000001"
            type(self).collections = {empty_id: ({"Id": empty_id, "Type": "BoxSet",
                                                  "Name": "Empty Collection", "CanDelete": True}, set())}
            return super().do_POST()
        if path == "/Collections" or path.startswith("/Collections/"):
            query = {k.lower(): v for k, v in parse_qs(url.query).items()}
            members = {i.replace("-", "") for ids in query.get("ids", []) for i in ids.split(",") if i}
            if not members.issubset({item["Id"] for item in self.items}):
                return self.respond({}, 400)
            if path == "/Collections":
                collection_id = uuid4().hex
                header = {"Id": collection_id, "Type": "BoxSet", "Name": query["name"][0], "CanDelete": True}
                self.collections[collection_id] = (header, members)
                return self.respond({"Id": collection_id})
            parts = path.strip("/").split("/")
            if len(parts) != 3 or parts[2] != "Items":
                return self.respond({}, 404)
            collection = self.collections.get(parts[1].replace("-", ""))
            if collection is None:
                return self.respond({}, 404)
            collection[1].update(members)
            return self.respond(None, 204)
        book = next((item for item in self.items if path == "/Items/" + item["Id"]
                     and item["Type"] == "Book"), None)
        if book is None:
            return self.respond({}, 404)
        update = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if "SeriesName" not in update or update != {**book, "SeriesName": update["SeriesName"]}:
            return self.respond({}, 400)
        # Exercise a server that accepts the second edit but fails to persist it.
        interrupted = "Interrupted Series"
        if update["SeriesName"] != interrupted or not any(item.get("SeriesName") == interrupted for item in self.items):
            book["SeriesName"] = update["SeriesName"]
        self.respond(None, 204)


class NavigationHandler(Handler):
    """Season choices and per-account profile failures or disappearing movies for navigation tests."""
    server_id = "49494949494949494949494949494949"
    libraries = [
        {"Id": "42000000000000000000000000000000", "Name": "Mixed Library", "CollectionType": "books"},
        {"Id": "49020000000000000000000000000000", "Name": "Music", "CollectionType": "music"},
        {"Id": "49030000000000000000000000000000", "Name": "Photos", "CollectionType": "photos"},
    ]
    series = {"Id": "49000000000000000000000000000000", "Name": "Navigation Series", "Type": "Series",
              "ProviderIds": {"Tmdb": "950000002", "Tvdb": "950000003"}}
    seasons = [{"Id": "49000000000000000000000000000001", "Name": "First Season", "Type": "Season", "IndexNumber": 1, "SeriesId": series["Id"]},
               {"Id": "49000000000000000000000000000002", "Name": "Second Season", "Type": "Season", "IndexNumber": 2, "SeriesId": series["Id"]}]
    genre = {"Id": "49040000000000000000000000000001", "Name": "Adventure", "Type": "Genre"}
    movie = {"Id": "49040000000000000000000000000002", "Name": "Local Fixture Movie", "Type": "Movie",
             "ProviderIds": {"Tmdb": "950000001"}, "Genres": ["Adventure"], "GenreItems": [genre]}
    festival = {"Id": "49040000000000000000000000000003", "Name": "Local Festival Movie",
                "Type": "Movie", "ProviderIds": {"Tmdb": "950000019"}}
    items = [series, movie, festival, {"Id": "49020000000000000000000000000001", "Type": "MusicAlbum", "Name": "Fixture Album"},
             {"Id": "49030000000000000000000000000001", "Type": "PhotoAlbum", "Name": "Fixture Photos"}]
    profile_accounts = {
        "profile-enabled": "49050000000000000000000000000001",
        "profile-disabled": "49050000000000000000000000000002",
    }
    profile_photos = set()
    pending_profiles = {}
    queue_movies = {}
    pending_playback = {}

    def episodes(self):
        return [
            {"Id": f"4901000000000000000000000000000{season['IndexNumber']}",
             "Type": "Episode", "Name": "Episode of " + season["Name"],
             "Overview": "Navigation episode details for " + season["Name"] + ".",
             "CanDownload": True, "UserData": {"PlaybackPositionTicks": 150000000},
             "SeriesId": self.series["Id"], "SeriesName": self.series["Name"],
             "SeasonId": season["Id"], "ParentIndexNumber": season["IndexNumber"], "IndexNumber": 1}
            for season in self.seasons
        ]

    def do_POST(self):
        if self.path == "/Users/AuthenticateByName":
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            username = body.get("Username", "")
            if username in self.profile_accounts:
                user_id = self.profile_accounts[username]
                self.profile_photos.add(user_id)
                return self.respond({"User": {**self.user, "Id": user_id, "Name": username},
                                     "AccessToken": username, "ServerId": self.server_id})
            user_id = username.removeprefix("queue-")
            user = self.user
            if len(user_id) == 32 and all(ch in "0123456789abcdef" for ch in user_id):
                if username.startswith("queue-"):
                    self.queue_movies.setdefault(user_id, True)
                else:
                    self.pending_profiles[user_id] = Event()
                user = {**user, "Id": user_id}
            return self.respond({"User": user, "AccessToken": "gus-navigation-fixture", "ServerId": self.server_id})
        url = urlsplit(self.path)
        if url.path == "/QuickConnect/Authorize":
            query = parse_qs(url.query)
            if "Token=profile-enabled" not in self.headers.get("Authorization", ""):
                return self.respond({}, 401)
            if query.get("userId") != [self.profile_accounts["profile-enabled"]]:
                return self.respond({}, 403)
            return self.respond(True) if query.get("code") == ["012345"] else self.respond({}, 404)
        parts = url.path.strip("/").split("/")
        if len(parts) == 3 and parts[0] == "fixture" and parts[1] in ("hold-playback", "fail-playback"):
            movie_id = parts[2]
            if movie_id not in self.queue_movies:
                return self.respond({}, 404)
            if parts[1] == "hold-playback":
                self.pending_playback[movie_id] = Event()
            else:
                pending = self.pending_playback.pop(movie_id, None)
                if pending is None:
                    return self.respond({}, 404)
                pending.set()
            return self.respond(None, 204)
        if len(parts) == 3 and parts[0] == "Items" and parts[2] == "PlaybackInfo" and parts[1] in self.queue_movies:
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            pending = self.pending_playback.get(parts[1])
            if pending is not None:
                pending.wait(timeout=60)
            try:
                self.respond({"MediaSources": []})
            except (BrokenPipeError, ConnectionResetError):
                pass  # Closing during preparation cancels the client's request.
            return
        if self.path.startswith("/fixture/remove-movie/"):
            movie_id = self.path.rsplit("/", 1)[-1]
            if movie_id not in self.queue_movies:
                return self.respond({}, 404)
            self.queue_movies[movie_id] = False
            return self.respond(None, 204)
        if self.path.startswith("/fixture/fail-profile/"):
            pending = self.pending_profiles.pop(self.path.rsplit("/", 1)[-1], None)
            if pending is None:
                return self.respond({}, 404)
            pending.set()
            return self.respond(None, 204)
        super().do_POST()

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/health":
            return self.respond({"fixture": "gus-navigation"})
        if url.path == "/QuickConnect/Enabled":
            return self.respond("Token=profile-enabled" in self.headers.get("Authorization", ""))
        if url.path == "/UserImage" and parse_qs(url.query).get("userId", [""])[0] in self.profile_photos:
            image = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(image)))
            self.end_headers()
            self.wfile.write(image)
            return
        if url.path == "/UserViews" or url.path.endswith("/Views"):
            return self.respond({"Items": [{**library, "Type": "CollectionFolder"} for library in self.libraries],
                                 "TotalRecordCount": len(self.libraries)})
        parts = url.path.split("/")
        if len(parts) >= 3 and parts[-2] == "Items" and parts[-1] in self.queue_movies:
            movie_id = parts[-1]
            if self.queue_movies[movie_id]:
                return self.respond({"Id": movie_id, "Type": "Movie", "Name": "Recoverable Movie"})
            return self.respond({}, 404)
        if url.path.startswith("/Users/") and url.path.count("/") == 2:
            user_id = url.path.rsplit("/", 1)[-1].replace("-", "")
            if user_id in ("Me", self.user["Id"]):
                return self.respond(self.user)
            for name, identifier in self.profile_accounts.items():
                if user_id == identifier:
                    user = {**self.user, "Name": name, "Id": identifier, "HasPassword": False}
                    if identifier in self.profile_photos:
                        user["PrimaryImageTag"] = "fixture-photo"
                    return self.respond(user)
            if user_id in self.queue_movies:
                return self.respond({**self.user, "Id": user_id})
            pending = self.pending_profiles.get(user_id)
            if pending is not None:
                pending.wait(timeout=60)
            return self.respond({}, 500)
        if url.path == f"/Shows/{self.series['Id']}/Seasons":
            return self.respond({"Items": self.seasons, "TotalRecordCount": len(self.seasons)})
        if len(parts) >= 3 and parts[-2] == "Items":
            item = next((item for item in self.seasons + self.episodes() if item["Id"] == parts[-1]), None)
            if item:
                return self.respond(item)
        query = {key.lower(): value[0] for key, value in parse_qs(url.query).items()}
        if url.path.endswith("/Items") and query.get("searchterm"):
            matches = [item for item in self.items if query["searchterm"].casefold() in item["Name"].casefold()]
            return self.respond({"Items": matches, "TotalRecordCount": len(matches)})
        if url.path.endswith("/Items") and query.get("genreids", "").replace("-", "") == self.genre["Id"]:
            return self.respond({"Items": [self.movie], "TotalRecordCount": 1})
        if url.path == f"/Shows/{self.series['Id']}/Episodes":
            season_id = query.get("seasonid", "").replace("-", "")
            episodes = [episode for episode in self.episodes() if episode["SeasonId"] == season_id]
            return self.respond({"Items": episodes, "TotalRecordCount": len(episodes)})
        super().do_GET()


    def do_DELETE(self):
        url = urlsplit(self.path)
        user_id = parse_qs(url.query).get("userId", [""])[0]
        if url.path == "/UserImage" and user_id in self.profile_photos:
            self.profile_photos.remove(user_id)
            return self.respond(None, 204)
        self.respond({}, 404)


class SynopsisHandler(Handler):
    """Short and long rights-cleared descriptions for the responsive detail tests."""
    items = [
        {"Id": "46000000000000000000000000000001", "Name": "A New City", "Type": "Series",
         "Overview": ("When a family moves from their farm to an unfamiliar city, every errand becomes an "
                      "adventure. Between meeting their neighbors and learning the bus routes, the children "
                      "find unexpected reminders of home in their new neighborhood.")},
        {"Id": "46000000000000000000000000000002", "Name": "The Backyard Launch", "Type": "Episode",
         "Overview": "The children build a backyard rocket to help their neighbor reach for the stars."},
    ]


class GenreHandler(Handler):
    """General search, typed related metadata lookup and account-filtered member queries."""
    genre = {"Id": "47000000000000000000000000000001", "Name": "Horror", "Type": "Genre",
             "ImageTags": {"Primary": "serverGenreImage"}}
    coastal = {"Id": "47000000000000000000000000000006", "Name": "Coastal Mystery", "Type": "Genre"}
    studio = {"Id": "47000000000000000000000000000005", "Name": "Lantern Pictures", "Type": "Studio"}
    beacon = {"Id": "47000000000000000000000000000007", "Name": "Beacon Works", "Type": "Studio"}
    actor = {"Id": "47000000000000000000000000000008", "Name": "Mara Lake", "Type": "Actor", "Role": "The Keeper"}
    director = {"Id": "47000000000000000000000000000009", "Name": "Rowan Vale", "Type": "Director"}
    members = [{"Id": "47000000000000000000000000000002", "Name": "The Lantern House", "Type": "Movie",
                "BackdropImageTags": ["lanternStill"],
                "Genres": ["Horror", "Coastal Mystery", "Unlisted Genre"], "GenreItems": [genre],
                "Studios": [studio, {"Name": "Beacon Works"}],
                "People": [actor, director, {"Name": "Jules North", "Type": "Actor", "Role": "Visitor"}]},
               {"Id": "47000000000000000000000000000003", "Name": "Night Radio", "Type": "Series"}]
    midnight_genre = {"Id": "47000000000000000000000000000004", "Name": "Midnight Mysteries", "Type": "Genre"}
    midnight_movies = [{"Id": f"4800{index:028d}", "Name": f"Midnight Story {index:02d}", "Type": "Movie"}
                       for index in range(1, 65)]
    # Keep the genre at result 48 and allow enough subsequent rows to clear the keyboard.
    items = [genre, *members, *midnight_movies[:47], midnight_genre, *midnight_movies[47:]]

    def do_GET(self):
        url = urlsplit(self.path)
        query = {key.lower(): value[0] for key, value in parse_qs(url.query).items()}
        if url.path.rstrip("/") in (f"/Items/{self.members[0]['Id']}/Images/Backdrop", f"/Items/{self.members[0]['Id']}/Images/Backdrop/0"):
            # Still from the Library of Congress public-domain copy of The Kiss (1896).
            # https://www.loc.gov/item/00694131/
            data = (Path(__file__).resolve().parents[3] / "Tests/Fixtures/RelatedMovieBackdrop.jpg").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if url.path == f"/Items/{self.members[0]['Id']}/Similar":
            matches = self.members[1:]
        elif url.path.endswith("/Items") and "searchterm" in query:
            matches = [item for item in self.items if query["searchterm"].casefold() in item["Name"].casefold()]
        elif url.path in ("/Genres", "/Studios"):
            candidates = [self.genre, self.coastal] if url.path == "/Genres" else [self.studio, self.beacon]
            matches = [item for item in candidates if query.get("searchterm", "").casefold() in item["Name"].casefold()]
        elif url.path.endswith("/Items") and "genreids" in query:
            by_genre = {self.genre["Id"]: self.members, self.coastal["Id"]: self.members[:1] + self.midnight_movies[:48],
                        self.midnight_genre["Id"]: self.members[1:]}
            matches = by_genre.get(query["genreids"].replace("-", ""), [])
        elif url.path.endswith("/Items") and "studioids" in query:
            matches = self.members[:1] if query["studioids"].replace("-", "") in (self.studio["Id"], self.beacon["Id"]) else []
        elif url.path.endswith("/Items") and "personids" in query:
            by_person = {self.actor["Id"]: self.members, self.director["Id"]: self.members[:1]}
            matches = by_person.get(query["personids"].replace("-", ""), [])
        else:
            return super().do_GET()
        offset = int(query.get("startindex", 0))
        limit = int(query.get("limit", 60))
        self.respond({"Items": matches[offset:offset + limit], "TotalRecordCount": len(matches), "StartIndex": offset})


class LiveTVHandler(Handler):
    """Disposable Guide, DVR and HLS fixture for in-app playback tests."""
    user = {**USER, "Policy": {"AuthenticationProviderId": "fixture", "PasswordResetProviderId": "fixture",
                               "EnableLiveTvAccess": True, "EnableLiveTvManagement": True}}
    server_id = "46464646464646464646464646464646"
    viewer_id = "46464646464646464646464646464647"
    library = {"Id": "46010000000000000000000000000000", "Name": "Live TV",
               "CollectionType": "livetv", "Type": "CollectionFolder"}
    channels = [
        {"Id": "46010000000000000000000000000001", "Type": "TvChannel", "Name": "Fixture One", "Number": "2.1"},
        {"Id": "46010000000000000000000000000002", "Type": "TvChannel", "Name": "Fixture Two", "ChannelNumber": "12"},
    ]
    movie = {"Id": "46010000000000000000000000000003", "Type": "Movie", "Name": "Fixture Movie",
             "OfficialRating": "TV-G", "Overview": "Synthetic video for fullscreen playback.", "RunTimeTicks": 950000000,
             "MediaSources": [{"Id": "fixture-source", "Container": "ts", "RunTimeTicks": 950000000}]}
    recording = {"Id": "46010000000000000000000000000004", "Type": "Recording", "Name": "Fixture Recording",
                 "OfficialRating": "TV-G", "RunTimeTicks": 950000000}
    items = [library, *channels, movie, recording]
    clock = datetime.now(timezone.utc).replace(second=0, microsecond=0)
    timers = {}
    lock = Lock()
    media = None
    refresh_next_lineup = Event()
    movie_playback_gate = None

    @classmethod
    def expand_lineup(cls):
        extra = [
            {"Id": f"4603{number:028d}", "Type": "TvChannel", "Name": f"Fixture Channel {number}",
             "ChannelNumber": str(number + 12), "OfficialRating": "TV-MA" if number == 25 else "TV-G"}
            for number in range(3, 51)
        ]
        cls.channels = cls.channels + extra
        cls.items = cls.items + extra

    def programs(self):
        half_hour = -(self.clock.minute % 30)
        programs = [
            {"Id": f"4602000000000000000000000000000{index + 1}", "Type": "Program", "Name": name,
             "ChannelId": self.channels[channel]["Id"], "ChannelName": self.channels[channel]["Name"],
             "OfficialRating": "TV-G", "StartDate": (self.clock + timedelta(minutes=start)).isoformat(),
             "EndDate": (self.clock + timedelta(minutes=end)).isoformat()}
            for index, (name, channel, start, end) in enumerate([
                ("Fixture Live", 0, -60, 60), ("Fixture Later", 1, 10, 70), ("Fixture Unconfirmed", 0, 70, 130),
                ("Fixture Crossing", 1, half_hour - 4, half_hour + 1), ("Fixture Five Minute", 1, 71, 76),
            ])
        ]
        # The final channel deliberately has no listings. Channel 24 has
        # overlapping airings and channel 25 exercises rating restrictions.
        for number, channel in enumerate(self.channels[2:-1], 3):
            intervals = [(-60, 60), (75, 180)]
            if number == 24:
                intervals.append((30, 65))
            for index, (start, end) in enumerate(intervals):
                programs.append({
                    "Id": f"4604{number:026d}{index:02d}", "Type": "Program",
                    "Name": f"Fixture {number} airing {index}", "ChannelId": channel["Id"],
                    "ChannelName": channel["Name"], "OfficialRating": channel["OfficialRating"],
                    "StartDate": (self.clock + timedelta(minutes=start)).isoformat(),
                    "EndDate": (self.clock + timedelta(minutes=end)).isoformat(),
                })
        return programs

    def do_GET(self):
        url = urlsplit(self.path)
        path = url.path
        query = {key.lower(): values[0] for key, values in parse_qs(url.query).items()}
        if path == "/health":
            return self.respond({"fixture": "gus-live-tv", "channels": len(self.channels)})
        if path == "/MediaSegments/" + self.movie["Id"]:
            segments = [{"Type": "Intro", "StartTicks": 0, "EndTicks": 200000000},
                        {"Type": "Outro", "StartTicks": 200000000, "EndTicks": self.movie["RunTimeTicks"]}]
            return self.respond({"Items": segments, "TotalRecordCount": len(segments)})
        if path == "/Users/" + self.viewer_id:
            return self.respond({**self.user, "Id": self.viewer_id,
                                 "Policy": {**self.user["Policy"], "EnableLiveTvManagement": False}})
        if path == "/LiveTv/Info":
            return self.respond({"IsEnabled": True, "EnabledUsers": [self.user["Id"], self.viewer_id]})
        if path == "/UserViews" or path.endswith("/Views"):
            return self.respond({"Items": [self.library], "TotalRecordCount": 1})
        if path == "/fixture/refresh-next-lineup":
            self.refresh_next_lineup.set()
            return self.respond({})
        if path == "/LiveTv/Channels":
            channels = [{**self.channels[0], "CurrentProgram": self.programs()[0]}, *self.channels[1:]]
            if self.refresh_next_lineup.is_set():
                self.refresh_next_lineup.clear()
                # Keep the native pull indicator visible in the UI test recording.
                Event().wait(4)
                channels[0]["Name"] = "Refreshed Channel"
            return self.respond({"Items": channels, "TotalRecordCount": len(channels)})
        if path == "/LiveTv/Recordings":
            return self.respond({"Items": [self.recording], "TotalRecordCount": 1})
        if path == "/LiveTv/Programs":
            programs = self.programs()
            if "minenddate" in query:
                start = datetime.fromisoformat(query["minenddate"])
                programs = [p for p in programs if datetime.fromisoformat(p["EndDate"]) > start]
            if "maxstartdate" in query:
                end = datetime.fromisoformat(query["maxstartdate"])
                programs = [p for p in programs if datetime.fromisoformat(p["StartDate"]) < end]
            programs.sort(key=lambda program: program["StartDate"], reverse=query.get("sortorder") == "Descending")
            offset = int(query.get("startindex", 0))
            size = int(query.get("limit", 200)) if len(self.channels) > 2 else 1
            return self.respond({"Items": programs[offset:offset + size], "TotalRecordCount": len(programs)})
        if path.startswith("/LiveTv/Programs/"):
            return self.respond(next((p for p in self.programs() if p["Id"] == path.rsplit("/", 1)[1]), {}))
        if path == "/LiveTv/Timers/Defaults":
            program = next((p for p in self.programs() if p["Id"] == query.get("programid")), None)
            return self.respond({"ProgramId": program["Id"], "ChannelId": program["ChannelId"]} if program else {},
                                200 if program else 404)
        if path == "/LiveTv/Timers":
            with self.lock:
                timers = list(self.timers.values())
            return self.respond({"Items": timers, "TotalRecordCount": len(timers)})
        if path.startswith("/fixture-media/") and self.media:
            file = self.media / Path(path).name
            if file.is_file() and file.suffix in (".m3u8", ".ts"):
                data = file.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "application/vnd.apple.mpegurl" if file.suffix == ".m3u8" else "video/mp2t")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
        super().do_GET()

    def do_POST(self):
        path = urlsplit(self.path).path
        if path == "/Users/AuthenticateByName":
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            viewer = body.get("Username") == "live-viewer"
            user = {**self.user, "Id": self.viewer_id} if viewer else self.user
            if not viewer:
                with self.lock:
                    self.timers.clear()
            return self.respond({"User": user, "AccessToken": "gus-live-viewer" if viewer else "gus-live-dvr",
                                 "ServerId": self.server_id})
        movie_id = self.movie["Id"]
        if path == f"/fixture/hold-playback/{movie_id}":
            type(self).movie_playback_gate = Event()
            return self.respond(None, 204)
        if path == f"/fixture/release-playback/{movie_id}":
            gate = self.movie_playback_gate
            if gate is None:
                return self.respond({}, 404)
            type(self).movie_playback_gate = None
            gate.set()
            return self.respond(None, 204)
        if path.endswith("/PlaybackInfo") and self.media:
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            source = {"Id": "fixture-source", "Container": "ts", "SupportsTranscoding": True,
                      "TranscodingUrl": "/fixture-media/live.m3u8"}
            item_id = path.split("/")[-2]
            gate = self.movie_playback_gate
            if item_id == movie_id and gate is not None:
                gate.wait(timeout=30)
            if any(item_id == channel["Id"] for channel in self.channels):
                source["LiveStreamId"] = "fixture-live-stream"
            return self.respond({"PlaySessionId": uuid4().hex, "MediaSources": [source]})
        if path == "/LiveTv/Timers":
            if "gus-live-dvr" not in self.headers.get("Authorization", "") and self.headers.get("X-Emby-Token") != "gus-live-dvr":
                return self.respond({}, 403)
            timer = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            program_id = timer.get("ProgramId", "")
            if program_id.endswith("3"):
                return self.respond(None, 204)  # Acknowledged but absent from readback.
            with self.lock:
                if program_id in self.timers:
                    return self.respond({}, 409)
                self.timers[program_id] = {**timer, "Id": uuid4().hex, "Status": "New"}
            return self.respond(None, 204)
        if path.startswith("/Sessions/Playing") or path == "/LiveStreams/Close":
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            return self.respond(None, 204)
        super().do_POST()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--series-editor", action="store_true", help="Serve the editable 12.4 fixture on port 5059")
    parser.add_argument("--synopses", action="store_true", help="Serve the responsive synopsis fixture on port 5060")
    parser.add_argument("--genres", action="store_true", help="Serve Jellyfin genre search on port 5061")
    parser.add_argument("--navigation", action="store_true", help="Serve profile and season navigation cases on port 5062")
    parser.add_argument("--live-tv", action="store_true", help="Serve Live TV guide and DVR cases on port 5064")
    parser.add_argument("--long-lineup", action="store_true", help="Expand --live-tv to 50 channels for wrapping tests")
    parser.add_argument("--live-media", type=Path, help="Directory with a synthetic live.m3u8 and MPEG-TS segments")
    args = parser.parse_args()
    port, handler = (5059, AdminHandler) if args.series_editor else (5058, Handler)
    if args.synopses:
        port, handler = 5060, SynopsisHandler
    if args.genres:
        port, handler = 5061, GenreHandler
    if args.navigation:
        port, handler = 5062, NavigationHandler
    if args.live_tv:
        port, handler = 5064, LiveTVHandler
        handler.media = args.live_media
        if args.long_lineup:
            handler.expand_lineup()
    ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever()
