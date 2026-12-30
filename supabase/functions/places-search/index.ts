// Busca de endereços. A chave Google fica só no servidor.
// Não registra a consulta nem coordenadas.
import { createClient } from "npm:@supabase/supabase-js@2";
import { googlePlaceDetails, searchPlaces } from "../_shared/places.ts";

const CORS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "Authorization, Content-Type, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS });
  }
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const anon = Deno.env.get("SUPABASE_ANON_KEY") ??
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
  if (!url || !anon) {
    return json({ error: "internal", message: "Erro interno." }, 500);
  }

  const auth = req.headers.get("Authorization") ?? "";
  const userClient = createClient(url, anon, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) {
    return json({ error: "unauthorized", message: "Sessão inválida." }, 401);
  }

  const { data: allowed, error: rateError } = await userClient.rpc(
    "places_search_consume",
  );
  if (rateError) {
    return json({ error: "internal", message: "Erro interno." }, 500);
  }
  if (allowed === false) {
    return json(
      { error: "rate_limited", message: "Muitas buscas. Espere um minuto." },
      429,
      { "Retry-After": "60" },
    );
  }

  let body: Record<string, unknown> = {};
  try {
    const parsed = await req.json();
    if (parsed && typeof parsed === "object") body = parsed as Record<string, unknown>;
  } catch {
    body = {};
  }

  const query = String(body.query ?? body.q ?? "").trim();
  const action = body.action === "geocode" ? "geocode" : "autocomplete";
  const placeId = String(body.placeId ?? "").trim();
  const lat = numberOrUndef(body.lat);
  const lng = numberOrUndef(body.lng);
  const key = Deno.env.get("GOOGLE_PLACES_API_KEY") ?? "";

  try {
    if (placeId && key) {
      const details = await googlePlaceDetails(placeId, key);
      return json({
        provider: "google",
        suggestions: details ? [details] : [],
      });
    }
    const result = await searchPlaces({
      query,
      action,
      lat,
      lng,
      apiKey: key || null,
    });
    return json(result);
  } catch {
    return json({ error: "places", message: "Não foi possível buscar o endereço." }, 502);
  }
});

function numberOrUndef(value: unknown): number | undefined {
  const n = typeof value === "number" ? value : Number(value);
  return Number.isFinite(n) ? n : undefined;
}

function json(
  body: Record<string, unknown>,
  status = 200,
  extra: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...CORS,
      ...extra,
    },
  });
}
