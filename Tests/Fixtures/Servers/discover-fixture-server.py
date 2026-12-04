#!/usr/bin/env python3
"""Synthetic Seerr UI fixture; binds only to 127.0.0.1 and stores state in memory.

Run beside the Jellyfin demo server before GusDiscoverConnectedUITests:
    python3 Tests/Fixtures/Servers/discover-fixture-server.py

This intentionally models a small API contract, not a production Seerr instance.
It uses no production credentials, external artwork, or outbound network requests.
"""

import argparse
import copy
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit


MOVIE_ID = 950000001
SHOW_ID = 950000002
FESTIVAL_IDS = range(950000011, 950000021)
PAGINATED_MOVIE_ID = 950000019
USER = {"id": 12, "displayName": "Gus Fixture Manager", "permissions": 48}
MANAGE_BLOCKLIST = 268_435_456
SESSION = "gus-fixture-session"
LOCK = threading.RLock()
STATE = {"requests": [], "events": [], "uncertainNext": False, "playableMatches": False, "manageBlocklist": False, "blockedMovie": False}


def fixture_user():
    permissions = USER["permissions"] | (MANAGE_BLOCKLIST if STATE["manageBlocklist"] else 0)
    return {**USER, "permissions": permissions}


def media(media_id, media_type):
    related = [record for record in STATE["requests"] if record["media"]["tmdbId"] == media_id]
    active = [record for record in related if record["status"] != 3]
    status = 3 if any(record["status"] == 2 for record in active) else 2 if active else 1
    if STATE["playableMatches"] and media_id in (MOVIE_ID, PAGINATED_MOVIE_ID):
        status = 5
    if STATE["blockedMovie"] and (media_id, media_type) == (MOVIE_ID, "movie"):
        status = 6
    result = {"id": 100 if media_type == "movie" else 101, "tmdbId": media_id, "mediaType": media_type, "status": status}
    if media_type == "tv":
        result["tvdbId"] = 950000003
        result["seasons"] = [
            {"seasonNumber": number, "status": 5 if STATE["playableMatches"] and media_id == SHOW_ID else status if any(
                any(season["seasonNumber"] == number for season in record.get("seasons", []))
                for record in active
            ) else 1}
            for number in [1, 2]
        ]
    return result


def record_model(record):
    result = copy.deepcopy(record)
    result["media"] = media(record["media"]["tmdbId"], record["type"])
    return result


def catalog_item(media_id):
    if media_id in FESTIVAL_IDS:
        index = media_id - FESTIVAL_IDS.start
        is_movie = index % 2 == 0
        item = {
            "id": media_id, "mediaType": "movie" if is_movie else "tv",
            "title" if is_movie else "name": f"Fixture Festival {index + 1}",
            "backdropPath": "/gus-festival-backdrop.png", "overview": "Festival catalog fixture.",
        }
        if STATE["playableMatches"] and media_id == PAGINATED_MOVIE_ID:
            item["mediaInfo"] = media(media_id, "movie")
        return item
    is_movie = media_id == MOVIE_ID
    media_type = "movie" if is_movie else "tv"
    info = media(media_id, media_type)
    info["requests"] = [record_model(record) for record in STATE["requests"] if record["media"]["tmdbId"] == media_id]
    item = {
        "id": media_id,
        "mediaType": media_type,
        "title" if is_movie else "name": "Gus Fixture Movie" if is_movie else "Gus Fixture Show",
        "releaseDate" if is_movie else "firstAirDate": "2026-01-01",
        "overview": "A synthetic title used to verify Gus discovery and request workflows.",
        "voteAverage": 7.5,
        "runtime": 108 if is_movie else None,
        "backdropPath": "/gus-fictional-fixture.png",
        "credits": {"cast": [{"id": 950000004, "name": "Gus Fixture Actor", "character": "The Navigator"}], "crew": [{"id": 950000004, "name": "Gus Fixture Actor", "job": "Director"}]},
        "mediaInfo": info,
        "releases": {"results": [{"iso_3166_1": "US", "release_dates": [{"certification": "PG", "type": 3}]}]},
    }
    if is_movie:
        item["collection"] = {"id": 950000010, "name": "Gus Fixture Collection"}
    else:
        item["externalIds"] = {"tvdbId": 950000003}
        item["contentRatings"] = {"results": [{"iso_3166_1": "US", "rating": "TV-PG"}]}
        item["seasons"] = [
            {"seasonNumber": number, "name": f"Season {number}", "episodeCount": 8}
            for number in [1, 2]
        ]
    return item


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        # Never log request bodies or cookies, even for synthetic credentials.
        pass

    def respond(self, value, status=200, cookie=None):
        body = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if cookie:
            self.send_header("Set-Cookie", cookie)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        with LOCK:
            self.handle_get()

    def handle_get(self):
        parsed = urlsplit(self.path)
        path, query = parsed.path, parse_qs(parsed.query)
        if path == "/__fixture/health":
            return self.respond({"fixture": "gus-discover", "version": 1})
        if path == "/__fixture/state":
            return self.respond(copy.deepcopy(STATE))
        event = {"method": "GET", "path": path}
        if path == "/api/v1/search" and query.get("query") == ["Gus Fixture Movie"]:
            event["exactFixtureMovieSearch"] = True
        STATE["events"].append(event)
        if path == "/api/v1/status":
            return self.respond({"version": "3.3.0"})
        if path == "/api/v1/settings/public":
            return self.respond({"initialized": True, "localLogin": True, "mediaServerLogin": True, "mediaServerType": 2, "enableSpecialEpisodes": False, "partialRequestsEnabled": True, "applicationTitle": "Gus Synthetic Seerr", "movie4kEnabled": False, "series4kEnabled": False})
        if not self.authenticated():
            return self.respond({}, 401)
        if path == "/api/v1/settings/discover":
            return self.respond([{"id": kind, "type": kind, "order": index, "enabled": True, "isBuiltIn": True} for index, kind in enumerate([4, 5, 6, 8, 9, 10, 12])])
        if path in ["/api/v1/discover/genreslider/movie", "/api/v1/discover/genreslider/tv"]:
            movie = path.endswith("/movie")
            return self.respond([{"id": 28 if movie else 10759, "name": "Action" if movie else "Action & Adventure", "backdrops": []}])
        if path == "/api/v1/user/12/quota":
            return self.respond({kind: {"days": 7, "limit": 10, "used": len(STATE["requests"]), "remaining": 10-len(STATE["requests"]), "restricted": False} for kind in ["movie", "tv"]})
        if path.startswith("/api/v1/person/"):
            if path.endswith("/combined_credits"):
                return self.respond({"cast": [catalog_item(MOVIE_ID)], "crew": [catalog_item(SHOW_ID)]})
            return self.respond({"id": 950000004, "name": "Gus Fixture Actor", "biography": "A fictional performer used only for local validation."})
        if "/season/" in path:
            number = int(path.split("/")[-1])
            return self.respond({"seasonNumber": number, "name": f"Season {number}", "episodeCount": 1, "episodes": [{"id": 1, "episodeNumber": 1, "name": "The Fixture", "overview": "Synthetic episode metadata."}]})
        if path.endswith("/recommendations") or path.endswith("/similar"):
            offset = (0 if "/movie/" in path else 1) + (2 if path.endswith("/similar") else 0)
            return self.respond({"page": 1, "totalPages": 1, "totalResults": 1, "results": [catalog_item(FESTIVAL_IDS[offset])]})
        if path == "/api/v1/collection/950000010":
            return self.respond({"id": 950000010, "name": "Gus Fixture Collection", "parts": [catalog_item(MOVIE_ID), catalog_item(FESTIVAL_IDS[0])]})
        if path == "/api/v1/auth/me":
            return self.respond(fixture_user())
        if path == "/api/v1/languages":
            return self.respond([{"iso_639_1": "en", "english_name": "English", "name": "English"}])
        movie_catalog = path in ["/api/v1/discover/movies", "/api/v1/discover/movies/studio/2"]
        tv_catalog = path in ["/api/v1/discover/tv", "/api/v1/discover/tv/network/213"]
        if movie_catalog or tv_catalog or path in ["/api/v1/discover/trending", "/api/v1/search"]:
            ids = [MOVIE_ID, SHOW_ID, *FESTIVAL_IDS]
            if path == "/api/v1/discover/trending":
                page = int(query.get("page", ["1"])[0])
                page_ids = ids[:6] if page == 1 else ids[6:] if page == 2 else []
                media_type = query.get("mediaType", ["all"])[0]
                if media_type in ("tv", "movie"):
                    page_ids = [i for i in page_ids if catalog_item(i)["mediaType"] == media_type]
                    ids = [i for i in ids if catalog_item(i)["mediaType"] == media_type]
                return self.respond({"page": page, "totalPages": 2, "totalResults": len(ids), "results": [catalog_item(i) for i in page_ids]})
            if movie_catalog or tv_catalog:
                # Seerr applies this query as a TMDB original-language filter.
                ids = [MOVIE_ID if movie_catalog else SHOW_ID] if query.get("language", ["en"])[0] == "en" else []
                if "genre" in query and query["genre"] != ["28" if movie_catalog else "10759"]:
                    ids = []
            items = [catalog_item(media_id) for media_id in ids]
            search = query.get("query", [""])[0].lower()
            items = [item for item in items if search in item.get("title", item.get("name", "")).lower()]
            return self.respond({"page": 1, "totalPages": 1, "totalResults": len(items), "results": items})
        if path == f"/api/v1/movie/{MOVIE_ID}":
            return self.respond(catalog_item(MOVIE_ID))
        if path == f"/api/v1/tv/{SHOW_ID}":
            return self.respond(catalog_item(SHOW_ID))
        if STATE["playableMatches"] and path == f"/api/v1/movie/{PAGINATED_MOVIE_ID}":
            return self.respond(catalog_item(PAGINATED_MOVIE_ID))
        if path.startswith(("/api/v1/movie/", "/api/v1/tv/")) and path.rsplit("/", 1)[-1].isdigit():
            item_id = int(path.rsplit("/", 1)[1])
            if item_id in FESTIVAL_IDS:
                item = catalog_item(item_id)
                if path == f"/api/v1/{item['mediaType']}/{item_id}":
                    return self.respond(item)
        if path in ["/api/v1/request", "/api/v1/user/12/requests"]:
            records = STATE["requests"]
            if query.get("filter") == ["pending"]:
                records = [record for record in records if record["status"] == 1]
            if "requestedBy" in query:
                records = [record for record in records if str(record["requestedBy"]["id"]) == query["requestedBy"][0]]
            skip = max(0, int(query.get("skip", ["0"])[0]))
            take = max(1, int(query.get("take", ["20"])[0]))
            return self.respond({"pageInfo": {"pages": max(1, (len(records) + take - 1) // take), "pageSize": take, "results": len(records), "page": skip // take + 1}, "results": [record_model(record) for record in records[skip:skip + take]]})
        if path.startswith("/api/v1/request/"):
            record = self.find_record(path.split("/")[-1])
            return self.respond(record_model(record) if record else {}, 200 if record else 404)
        return self.respond({}, 404)

    def do_POST(self):
        with LOCK:
            self.handle_post()

    def handle_post(self):
        path = urlsplit(self.path).path
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        except (ValueError, json.JSONDecodeError):
            return self.respond({}, 400)
        if path == "/__fixture/reset":
            STATE["requests"].clear()
            STATE["events"].clear()
            STATE["uncertainNext"] = bool(body.get("uncertainNext", False))
            STATE["playableMatches"] = bool(body.get("playableMatches", False))
            STATE["manageBlocklist"] = bool(body.get("manageBlocklist", False))
            STATE["blockedMovie"] = False
            return self.respond({"reset": True})
        STATE["events"].append({"method": "POST", "path": path})
        if path in ["/api/v1/auth/local", "/api/v1/auth/jellyfin"]:
            valid_user = body.get("email") == "fixture@example.invalid" if path.endswith("/local") else body.get("username") == "fixture"
            if not valid_user or body.get("password") != "gus-fixture-only":
                return self.respond({}, 401)
            return self.respond(fixture_user(), cookie=f"connect.sid={SESSION}; Path=/; HttpOnly; SameSite=Lax")
        if not self.authenticated():
            return self.respond({}, 401)
        if path == "/api/v1/auth/logout":
            return self.respond({}, cookie="connect.sid=; Path=/; Max-Age=0")
        if path == "/api/v1/blocklist":
            if not STATE["manageBlocklist"]:
                return self.respond({}, 403)
            if (body.get("tmdbId"), body.get("mediaType"), body.get("user")) != (MOVIE_ID, "movie", USER["id"]):
                return self.respond({}, 400)
            if STATE["blockedMovie"]:
                return self.respond({}, 409)
            STATE["blockedMovie"] = True
            return self.respond({}, 201)
        if path == "/api/v1/request":
            media_id, media_type = body.get("mediaId"), body.get("mediaType")
            if (media_id, media_type) not in [(MOVIE_ID, "movie"), (SHOW_ID, "tv")]:
                return self.respond({}, 400)
            if any(record["media"]["tmdbId"] == media_id and record["status"] != 3 for record in STATE["requests"]):
                return self.respond({}, 409)
            record = {"id": len(STATE["requests"]) + 1, "status": 1, "type": media_type, "media": {"tmdbId": media_id, "mediaType": media_type}, "requestedBy": USER, "createdAt": "2026-10-25T12:00:00.000Z", "is4k": False, "seasons": [{"seasonNumber": number} for number in (body.get("seasons") or [])]}
            STATE["requests"].append(record)
            if STATE["uncertainNext"]:
                STATE["uncertainNext"] = False
                return self.respond({}, 500)
            return self.respond(record_model(record), 201)
        parts = path.split("/")
        if len(parts) == 6 and parts[1:4] == ["api", "v1", "request"] and parts[5] in ["approve", "decline"]:
            record = self.find_record(parts[4])
            if not record:
                return self.respond({}, 404)
            if record["status"] != 1:
                return self.respond({}, 409)
            record["status"] = 2 if parts[5] == "approve" else 3
            return self.respond(record_model(record))
        return self.respond({}, 404)

    def do_DELETE(self):
        with LOCK:
            if not self.authenticated():
                return self.respond({}, 401)
            path = urlsplit(self.path).path
            STATE["events"].append({"method": "DELETE", "path": path})
            if path.startswith("/api/v1/request/"):
                record = self.find_record(path.split("/")[-1])
                if record and record["status"] == 1:
                    STATE["requests"].remove(record)
                    return self.respond({}, 200)
                return self.respond({}, 404)
            return self.respond({}, 404)

    def authenticated(self):
        return f"connect.sid={SESSION}" in self.headers.get("Cookie", "")

    @staticmethod
    def find_record(record_id):
        return next((record for record in STATE["requests"] if str(record["id"]) == record_id), None)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=5056)
    arguments = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", arguments.port), Handler)
    print(f"Gus Discover synthetic fixture listening on http://127.0.0.1:{arguments.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
