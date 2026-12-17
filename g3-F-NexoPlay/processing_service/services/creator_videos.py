"""Private, cursor-paginated inventory for the authenticated video owner."""

import base64
import binascii
import json
from datetime import datetime, timezone
from uuid import UUID

from sqlalchemy import and_, or_, select

from shared.services.database import SessionLocal
from shared.services.video_metadata_service import VideoMetadataRecord


def decode_cursor(cursor: str) -> tuple[datetime, UUID]:
    try:
        data = json.loads(base64.b64decode(cursor, altchars=b"-_", validate=True))
        created_at = datetime.fromisoformat(data["created_at"])
        if created_at.tzinfo is None:
            raise ValueError("Timestamp must include a timezone")
        return created_at, UUID(data["id"])
    except (ValueError, TypeError, KeyError, AttributeError, binascii.Error, UnicodeError) as error:
        raise ValueError("Invalid pagination cursor.") from error


def encode_cursor(video: VideoMetadataRecord) -> str:
    return base64.urlsafe_b64encode(json.dumps({
        "created_at": (video.created_at if video.created_at.tzinfo else video.created_at.replace(tzinfo=timezone.utc)).isoformat(),
        "id": str(video.id),
    }).encode()).decode()


class CreatorVideoService:
    def __init__(self, session_factory=None):
        self.sessions = session_factory or SessionLocal

    def list_owned(self, owner_id: UUID, *, limit: int = 20, cursor: str | None = None,
                   status: str | None = None, query: str = "") -> dict:
        statement = select(VideoMetadataRecord).where(VideoMetadataRecord.owner_id == owner_id)
        if status:
            statement = statement.where(VideoMetadataRecord.status == status)
        if query.strip():
            statement = statement.where(VideoMetadataRecord.title.icontains(query.strip(), autoescape=True))
        if cursor:
            created_at, video_id = decode_cursor(cursor)
            statement = statement.where(or_(
                VideoMetadataRecord.created_at < created_at,
                and_(VideoMetadataRecord.created_at == created_at, VideoMetadataRecord.id < video_id),
            ))
        statement = statement.order_by(
            VideoMetadataRecord.created_at.desc(), VideoMetadataRecord.id.desc(),
        ).limit(limit + 1)
        with self.sessions() as session:
            videos = session.scalars(statement).all()
            page = videos[:limit]
            return {
                "items": [self.serialize(video) for video in page],
                "nextCursor": encode_cursor(page[-1]) if len(videos) > limit else None,
            }

    @staticmethod
    def serialize(video: VideoMetadataRecord) -> dict:
        fields = "id title description category status original_filename created_at updated_at duration_seconds size_bytes"
        return {
            **{name: getattr(video, name) for name in fields.split()},
            "has_thumbnail": bool(video.thumbnail_object_key),
        }
