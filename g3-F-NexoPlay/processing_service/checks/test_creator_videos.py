"""Exercise Studio's private inventory against a real SQLAlchemy database."""

import base64
import json
from datetime import datetime, timedelta, timezone
from uuid import UUID

import jwt
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from processing_service.services.creator_videos import CreatorVideoService
from shared.services.video_metadata_service import VideoMetadataRecord


OWNER = UUID("00000000-0000-4000-8000-000000000001")
OTHER = UUID("00000000-0000-4000-8000-000000000002")
SECRET = "studio-check-only-secret-at-least-32-characters"


@pytest.fixture
def inventory():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    VideoMetadataRecord.__table__.create(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    with sessions.begin() as session:
        for index, state in enumerate(["PENDING", "PROCESSING", "FAILED", "COMPLETED", "COMPLETED", "COMPLETED"], start=1):
            session.add(VideoMetadataRecord(
                id=UUID(int=index), owner_id=OWNER, title=f"Video {index}", status=state,
                created_at=datetime(2026, 12, 1, tzinfo=timezone.utc),
            ))
        session.add(VideoMetadataRecord(id=UUID(int=99), owner_id=OTHER, title="Private other video", status="FAILED"))
    yield CreatorVideoService(sessions), sessions
    engine.dispose()


@pytest.fixture
def client(inventory, monkeypatch):
    monkeypatch.setenv("JWT_SECRET", SECRET)
    monkeypatch.setenv("MINIO_ROOT_USER", "studio-test")
    monkeypatch.setenv("MINIO_ROOT_PASSWORD", "studio-test-password")
    from processing_service import main
    monkeypatch.setattr(main, "CreatorVideoService", lambda: inventory[0])
    # No lifespan: these checks must never contact the deployed DB or storage.
    return TestClient(main.app)


def headers(owner=OWNER, *, expired=False):
    token = jwt.encode({"sub": str(owner), "exp": datetime.now(timezone.utc) + timedelta(hours=-1 if expired else 1)}, SECRET, algorithm="HS256")
    return {"Authorization": f"Bearer {token}"}


def test_lists_every_state_without_exposing_other_owners_or_storage(client):
    response = client.get(f"/videos?owner_id={OTHER}", headers={**headers(), "x-user-id": str(OTHER)})
    assert response.status_code == 200
    body = response.json()
    assert len(body["items"]) == 6
    assert {item["status"] for item in body["items"]} == {"PENDING", "PROCESSING", "FAILED", "COMPLETED"}
    assert body["nextCursor"] is None
    assert all("owner_id" not in item and "original_object_key" not in item for item in body["items"])
    other = client.get("/videos", headers=headers(OTHER)).json()
    assert [item["title"] for item in other["items"]] == ["Private other video"]


def test_pagination_handles_timestamp_ties_and_new_uploads(client, inventory):
    first = client.get("/videos?limit=2", headers=headers()).json()
    assert [item["id"] for item in first["items"]] == [str(UUID(int=6)), str(UUID(int=5))]
    with inventory[1].begin() as session:
        session.add(VideoMetadataRecord(id=UUID(int=100), owner_id=OWNER, title="New upload", status="PENDING"))
    second = client.get("/videos", params={"limit": 2, "cursor": first["nextCursor"]}, headers=headers()).json()
    third = client.get("/videos", params={"limit": 2, "cursor": second["nextCursor"]}, headers=headers()).json()
    assert [item["id"] for item in second["items"] + third["items"]] == [str(UUID(int=n)) for n in [4, 3, 2, 1]]
    assert third["nextCursor"] is None


def test_search_and_status_filters_are_applied_before_pagination(client, inventory):
    assert len(client.get("/videos?status=COMPLETED&limit=1", headers=headers()).json()["items"]) == 1
    result = client.get("/videos?q=VIDEO%203&status=FAILED", headers=headers()).json()
    assert [item["id"] for item in result["items"]] == [str(UUID(int=3))]
    with inventory[1].begin() as session:
        session.add_all([
            VideoMetadataRecord(owner_id=OWNER, title="100%_complete", status="COMPLETED"),
            VideoMetadataRecord(owner_id=OWNER, title="100XXcomplete", status="COMPLETED"),
        ])
    result = client.get("/videos", params={"q": "%_"}, headers=headers()).json()
    assert [item["title"] for item in result["items"]] == ["100%_complete"]


@pytest.mark.parametrize("auth", [{}, {"x-user-id": str(OWNER)}, {"Authorization": "Bearer forged"}, headers(expired=True)])
def test_inventory_requires_a_verified_unexpired_jwt(client, auth):
    assert client.get("/videos", headers=auth).status_code == 401


@pytest.mark.parametrize("query", ["limit=0", "limit=101", "limit=abc", "status=UNKNOWN", "q=" + "a" * 256])
def test_rejects_invalid_query_parameters(client, query):
    assert client.get(f"/videos?{query}", headers=headers()).status_code == 422


@pytest.mark.parametrize("cursor", ["bad!", "e30=", base64.urlsafe_b64encode(json.dumps({"created_at": "2026-12-01", "id": str(OWNER)}).encode()).decode(), base64.urlsafe_b64encode(json.dumps({"created_at": "2026-12-01T00:00:00+00:00", "id": 7}).encode()).decode()])
def test_rejects_malformed_cursors(client, cursor):
    assert client.get("/videos", params={"cursor": cursor}, headers=headers()).status_code == 400


def test_empty_inventory_has_no_next_page(client):
    assert client.get("/videos", headers=headers(UUID(int=999))).json() == {"items": [], "nextCursor": None}
