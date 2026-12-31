from __future__ import annotations

from dataclasses import dataclass, asdict
from typing import Literal


@dataclass(frozen=True)
class RadioStation:
    id: str
    name: str
    subtitle: str
    source: Literal["caster", "zeno"]
    genre: str
    frequency: str
    location: str
    # Caster.fm fields
    caster_public_token: str | None = None
    caster_referer: str | None = None
    # Zeno.fm fields
    zeno_slug: str | None = None
    zeno_mount: str | None = None
    zeno_station_id: str | None = None

    def to_dict(self) -> dict:
        return asdict(self)


STATIONS: list[RadioStation] = [
    RadioStation(
        id="radio-tonga-1",
        name="Radio Tonga 1 (A3Z)",
        subtitle="Tonga Broadcasting Commission · Official Stream",
        source="caster",
        genre="News / Talk / Public",
        frequency="1017 AM",
        location="Nuku'alofa, Tonga",
        caster_public_token="cbd50e89-3dfb-4674-ad2f-dde75c56a1d1",
        caster_referer="https://tbc.to/",
    ),
    RadioStation(
        id="zeno-broadcom-one",
        name="BroadComRadio ONE",
        subtitle="Tonga Broadcasting · FM 87.5",
        source="zeno",
        genre="General",
        frequency="87.5 FM",
        location="Nuku'alofa, Tonga",
        zeno_slug="BroadcomRadio-One",
        zeno_mount="s5lkt7qahv2tv",
        zeno_station_id="ced6f478-3ee5-420e-af56-1530d50d87ba",
    ),
    RadioStation(
        id="zeno-broadcom-two",
        name="BroadCom Two",
        subtitle="Tonga Broadcasting · News & Talk",
        source="zeno",
        genre="News / Talk",
        frequency="89.1 FM",
        location="Nuku'alofa, Tonga",
        zeno_slug="broadcom-two",
        zeno_mount="pw558u17t68uv",
    ),
    RadioStation(
        id="zeno-letio-tonga",
        name="Letio Tonga Broadcom 87.5 FM",
        subtitle="Tonga Broadcom Relay",
        source="zeno",
        genre="News / Talk",
        frequency="87.5 FM",
        location="Tonga",
        zeno_slug="letio-tonga-broadcom-87-5-fm",
        zeno_mount="ame0ehzmb",
    ),
    RadioStation(
        id="zeno-fm875",
        name="FM87.5 Station One",
        subtitle="Nuku'alofa Talk & Community",
        source="zeno",
        genre="News / Talk",
        frequency="87.5 FM",
        location="Tonga",
        zeno_slug="fm87-5-station",
        zeno_mount="21fd8gs48a0uv",
    ),
    RadioStation(
        id="zeno-fm891",
        name="FM89.1 Station Two",
        subtitle="Tonga Second Channel",
        source="zeno",
        genre="News / Talk",
        frequency="89.1 FM",
        location="Tonga",
        zeno_slug="fm89-1-station-two",
        zeno_mount="307eyq3485quv",
    ),
    RadioStation(
        id="zeno-kalofiama",
        name="Kalofiama o e Amanaki",
        subtitle="Tongan Community & Talk",
        source="zeno",
        genre="General",
        frequency="Online",
        location="Tonga",
        zeno_slug="kalofiama-o-e-amanaki",
        zeno_mount="v4kaet5ab1ntv",
        zeno_station_id="bdba85e6-566b-4832-bf35-31c3a41d039f",
    ),
    RadioStation(
        id="zeno-ekinakiaki",
        name="Ekinakiaki",
        subtitle="Tongan Religious & Talk",
        source="zeno",
        genre="Religious",
        frequency="Online",
        location="Tonga",
        zeno_slug="ekinakiaki",
        zeno_mount="5mnmpvhbqrhvv",
    ),
    RadioStation(
        id="zeno-vtf-home",
        name="Radio VTF Home 24/7",
        subtitle="Tongan Music & Variety",
        source="zeno",
        genre="Music",
        frequency="Online",
        location="Tonga",
        zeno_slug="radio-vtf-home-24-7",
        zeno_mount="26c825ma29duv",
    ),
    RadioStation(
        id="zeno-vtf-sf-1",
        name="RADIO VTF SAN FRANCISCO 1",
        subtitle="Tongan Diaspora Broadcast",
        source="zeno",
        genre="Religious",
        frequency="Online",
        location="Tonga / Diaspora",
        zeno_slug="radio-vtf-san-francisco-1",
        zeno_mount="6eunnrdcfphvv",
    ),
    RadioStation(
        id="zeno-vtf-sf",
        name="Radio VTF San Francisco",
        subtitle="Tongan Diaspora Channel 2",
        source="zeno",
        genre="Religious",
        frequency="Online",
        location="Tonga / Diaspora",
        zeno_slug="radio-vtf-san-francisco-u02z",
        zeno_mount="0nad6mtd6k5tv",
    ),
]

STATIONS_BY_ID: dict[str, RadioStation] = {s.id: s for s in STATIONS}
