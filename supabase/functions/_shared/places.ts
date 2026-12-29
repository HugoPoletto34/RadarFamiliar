export type PlaceHit = {
  placeId?: string;
  label: string;
  lat?: number;
  lng?: number;
};

export type PlacesResult = {
  provider: "google" | "nominatim";
  suggestions: PlaceHit[];
};

const NOMINATIM_UA = "Pino/1.0 (hugopoletto34@gmail.com)";

export async function searchPlaces(opts: {
  query: string;
  action: "autocomplete" | "geocode";
  lat?: number;
  lng?: number;
  apiKey?: string | null;
}): Promise<PlacesResult> {
  const query = opts.query.trim();
  if (query.length < 3) return { provider: opts.apiKey ? "google" : "nominatim", suggestions: [] };

  const key = opts.apiKey?.trim();
  if (key) {
    try {
      return {
        provider: "google",
        suggestions: opts.action === "autocomplete"
          ? await googleAutocomplete(query, key, opts.lat, opts.lng)
          : await googleGeocode(query, key, opts.lat, opts.lng),
      };
    } catch {
      // cai no Nominatim só na geocodificação
    }
  }

  if (opts.action === "autocomplete") {
    return { provider: "nominatim", suggestions: [] };
  }
  return { provider: "nominatim", suggestions: await nominatimGeocode(query) };
}

async function googleAutocomplete(
  query: string,
  key: string,
  lat?: number,
  lng?: number,
): Promise<PlaceHit[]> {
  const url = new URL("https://maps.googleapis.com/maps/api/place/autocomplete/json");
  url.searchParams.set("input", query);
  url.searchParams.set("key", key);
  url.searchParams.set("language", "pt-BR");
  url.searchParams.set("components", "country:br");
  if (lat != null && lng != null) {
    url.searchParams.set("location", `${lat},${lng}`);
    url.searchParams.set("radius", "50000");
  }
  const json = await getJson(url);
  const preds = Array.isArray(json.predictions) ? json.predictions : [];
  const out: PlaceHit[] = [];
  for (const raw of preds.slice(0, 6)) {
    const p = raw as Record<string, unknown>;
    const desc = String(p.description ?? "").trim();
    const id = String(p.place_id ?? "").trim();
    if (desc) out.push({ placeId: id || undefined, label: desc });
  }
  return out;
}

export async function googlePlaceDetails(
  placeId: string,
  key: string,
): Promise<PlaceHit | null> {
  const url = new URL("https://maps.googleapis.com/maps/api/place/details/json");
  url.searchParams.set("place_id", placeId);
  url.searchParams.set("key", key);
  url.searchParams.set("language", "pt-BR");
  url.searchParams.set("fields", "formatted_address,geometry,name");
  const json = await getJson(url);
  const result = json.result as Record<string, unknown> | undefined;
  if (!result) return null;
  const geom = result.geometry as Record<string, unknown> | undefined;
  const loc = geom?.location as Record<string, unknown> | undefined;
  const lat = Number(loc?.lat);
  const lng = Number(loc?.lng);
  const label = String(result.formatted_address ?? result.name ?? "").trim();
  if (!label || !Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  return { placeId, label, lat, lng };
}

async function googleGeocode(
  query: string,
  key: string,
  lat?: number,
  lng?: number,
): Promise<PlaceHit[]> {
  const url = new URL("https://maps.googleapis.com/maps/api/geocode/json");
  url.searchParams.set("address", query);
  url.searchParams.set("key", key);
  url.searchParams.set("language", "pt-BR");
  url.searchParams.set("region", "br");
  if (lat != null && lng != null) {
    url.searchParams.set("bounds", `${lat - 0.3},${lng - 0.3}|${lat + 0.3},${lng + 0.3}`);
  }
  const json = await getJson(url);
  const results = Array.isArray(json.results) ? json.results : [];
  const out: PlaceHit[] = [];
  for (const raw of results.slice(0, 5)) {
    const r = raw as Record<string, unknown>;
    const geom = r.geometry as Record<string, unknown> | undefined;
    const loc = geom?.location as Record<string, unknown> | undefined;
    const plat = Number(loc?.lat);
    const plng = Number(loc?.lng);
    const label = String(r.formatted_address ?? "").trim();
    if (label && Number.isFinite(plat) && Number.isFinite(plng)) {
      out.push({ label, lat: plat, lng: plng, placeId: String(r.place_id ?? "") || undefined });
    }
  }
  return out;
}

async function nominatimGeocode(query: string): Promise<PlaceHit[]> {
  const url = new URL("https://nominatim.openstreetmap.org/search");
  url.searchParams.set("q", query);
  url.searchParams.set("format", "jsonv2");
  url.searchParams.set("limit", "3");
  url.searchParams.set("addressdetails", "0");
  url.searchParams.set("countrycodes", "br");
  const res = await fetch(url, {
    headers: { "User-Agent": NOMINATIM_UA, Accept: "application/json" },
  });
  if (!res.ok) return [];
  const json = await res.json();
  if (!Array.isArray(json)) return [];
  const out: PlaceHit[] = [];
  for (const raw of json) {
    const r = raw as Record<string, unknown>;
    const lat = Number(r.lat);
    const lng = Number(r.lon);
    const label = String(r.display_name ?? "").trim();
    if (label && Number.isFinite(lat) && Number.isFinite(lng)) {
      out.push({ label, lat, lng });
    }
  }
  return out;
}

async function getJson(url: URL): Promise<Record<string, unknown>> {
  const res = await fetch(url);
  if (!res.ok) throw new Error("places_http");
  const json = await res.json();
  if (!json || typeof json !== "object") throw new Error("places_json");
  return json as Record<string, unknown>;
}
