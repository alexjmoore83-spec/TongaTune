from __future__ import annotations

from dataclasses import dataclass
import json
import re
import uuid
import requests

from backend.stations import RadioStation

USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36"
)


@dataclass
class ResolvedStream:
    url: str
    headers: dict[str, str]
    station_name: str
    metadata_sse_url: str | None = None


def resolve_caster_stream(station: RadioStation, timeout: float = 12.0) -> ResolvedStream:
    """Fetch a fresh per-session Caster.fm streamToken and mountpoint URL."""
    if not station.caster_public_token:
        raise ValueError(f"Station {station.id} missing caster_public_token")

    frame_id = f"cstr{uuid.uuid4().hex[:10]}"
    widget_url = (
        f"https://widgets.cloud.caster.fm/player/"
        f"?token={station.caster_public_token}&frameId={frame_id}"
        f"&theme=light&color=810002&desktop=false"
    )
    resp = requests.get(
        widget_url,
        headers={
            "User-Agent": USER_AGENT,
            "Referer": station.caster_referer or "https://tbc.to/",
        },
        timeout=timeout,
    )
    resp.raise_for_status()
    html = resp.text

    token_match = re.search(r"streamToken\s*=\s*'([^']+)'", html)
    if not token_match:
        raise RuntimeError("Caster.fm widget did not return a streamToken")
    stream_token = token_match.group(1)

    acct_match = re.search(r"window\.casterfmCloud\.account\s*=\s*JSON\.parse\('(.*?)'\)", html)
    if not acct_match:
        raise RuntimeError("Caster.fm widget did not return account metadata")
    # Decode JS unicode-escaped JSON string (\u0022 -> ", \/ -> /)
    raw_json = acct_match.group(1).encode("utf-8").decode("unicode_escape")
    account = json.loads(raw_json)

    server = account["streaming_server"]
    domain = server["domain"]
    port = account["streaming_server_port"]
    channels = account.get("channels") or []
    if not channels:
        raise RuntimeError("Caster.fm account returned no channels")
    mount = channels[0]["streaming_server_mountpoint"]
    channel_name = channels[0].get("name") or station.name

    stream_url = f"https://{domain}:{port}/{mount}?token={stream_token}"
    return ResolvedStream(
        url=stream_url,
        headers={
            "User-Agent": USER_AGENT,
            "Referer": "https://widgets.cloud.caster.fm/",
            "Origin": "https://widgets.cloud.caster.fm",
        },
        station_name=channel_name,
    )


def resolve_zeno_stream(station: RadioStation, timeout: float = 12.0) -> ResolvedStream:
    """Resolve a Zeno.fm Tonga station stream URL with required playback headers."""
    mount = station.zeno_mount
    title = station.name

    if station.zeno_slug and not mount:
        meta = requests.get(
            f"https://zeno.fm/api/stations/{station.zeno_slug}",
            headers={"User-Agent": USER_AGENT},
            timeout=timeout,
        )
        meta.raise_for_status()
        data = meta.json()
        mount = data.get("streamName")
        title = data.get("title") or title

    if not mount:
        raise RuntimeError(f"No Zeno mount available for {station.id}")

    return ResolvedStream(
        url=f"https://stream.zeno.fm/{mount}",
        headers={
            "User-Agent": USER_AGENT,
            "Referer": "https://zeno.fm/",
            "Range": "bytes=0-",
        },
        station_name=title,
        metadata_sse_url=f"https://api.zeno.fm/mounts/metadata/subscribe/{mount}",
    )


def resolve_station_stream(station: RadioStation) -> ResolvedStream:
    if station.source == "caster":
        return resolve_caster_stream(station)
    if station.source == "zeno":
        return resolve_zeno_stream(station)
    raise ValueError(f"Unsupported station source: {station.source}")
