import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { hashToken, isIntegrationTokenFormat } from "./crypto.ts";
import {
  authorizeRoute,
  isUuid,
  matchRoute,
  normalizePath,
  parseBearerToken,
} from "./http.ts";

Deno.test("parseBearerToken lê o esquema Bearer", () => {
  assertEquals(parseBearerToken("Bearer pino_abc"), "pino_abc");
  assertEquals(parseBearerToken("bearer pino_abc"), "pino_abc");
  assertEquals(parseBearerToken("pino_abc"), null);
  assertEquals(parseBearerToken(null), null);
});

Deno.test("formato do token pino_", () => {
  assertEquals(isIntegrationTokenFormat("pino_"), false);
  assertEquals(isIntegrationTokenFormat("ilv_abcdefghijklmnop"), false);
  assertEquals(isIntegrationTokenFormat("pino_" + "a".repeat(20)), true);
});

Deno.test("hash SHA-256 em hex minúsculo", async () => {
  const hash = await hashToken("pino_test");
  assertEquals(
    hash,
    "595ad3d6cfabc8f5e517a660e276bbade35ced467d34f076bf212d3d5ef83816",
  );
  assertEquals(await hashToken("pino_test"), hash);
});

Deno.test("normalizePath aceita prefixos da function", () => {
  assertEquals(normalizePath("/groups"), "/groups");
  assertEquals(normalizePath("/integration-api/groups"), "/groups");
  assertEquals(
    normalizePath("/functions/v1/integration-api/groups"),
    "/groups",
  );
  assertEquals(normalizePath("/functions/v1/integration-api"), "/");
  assertEquals(normalizePath("/groups/"), "/groups");
});

Deno.test("matchRoute só aceita a allowlist", () => {
  assertEquals(matchRoute("GET", "/")?.name, "health");
  assertEquals(matchRoute("GET", "/groups")?.name, "listGroups");
  assertEquals(matchRoute("GET", "/groups")?.scope, "read");
  const members = matchRoute(
    "GET",
    "/groups/11111111-1111-4111-8111-111111111111/members",
  );
  assertEquals(members?.name, "listMembers");
  assertEquals(members?.params.id, "11111111-1111-4111-8111-111111111111");
  const locs = matchRoute(
    "GET",
    "/groups/11111111-1111-4111-8111-111111111111/locations",
  );
  assertEquals(locs?.scope, "location:read");
  const stop = matchRoute(
    "POST",
    "/groups/11111111-1111-4111-8111-111111111111/sharing/stop",
  );
  assertEquals(stop?.scope, "sharing:stop");
  assertEquals(matchRoute("POST", "/me/sharing/stop")?.name, "stopAllSharing");
  assertEquals(matchRoute("GET", "/contacts")?.name, "listContacts");
  assertEquals(matchRoute("GET", "/contacts")?.scope, "read");
  assertEquals(matchRoute("POST", "/places/search")?.name, "searchPlaces");
  assertEquals(matchRoute("POST", "/places/search")?.scope, "trip:start");
  assertEquals(matchRoute("POST", "/trips")?.name, "startTrip");
  assertEquals(matchRoute("GET", "/trips/current")?.name, "currentTrip");
  assertEquals(matchRoute("GET", "/trips/current")?.scope, "trip:start");
  assertEquals(matchRoute("POST", "/trips/current/stop")?.name, "stopCurrentTrip");
  assertEquals(matchRoute("POST", "/trips/current/stop")?.scope, null);
  assertEquals(matchRoute("GET", "/secret"), null);
  assertEquals(matchRoute("DELETE", "/groups"), null);
  assertEquals(matchRoute("POST", "/groups"), null);
});

Deno.test("authorizeRoute exige o scope da rota", () => {
  const health = matchRoute("GET", "/")!;
  assertEquals(authorizeRoute(health, ["read"]).allowed, true);
  const locs = matchRoute(
    "GET",
    "/groups/11111111-1111-4111-8111-111111111111/locations",
  )!;
  const denied = authorizeRoute(locs, ["read"]);
  assertEquals(denied.allowed, false);
  assertEquals(denied.status, 403);
  assertEquals(denied.payload?.requiredScope, "location:read");
  assertEquals(authorizeRoute(locs, ["read", "location:read"]).allowed, true);
  const trips = matchRoute("POST", "/trips")!;
  assertEquals(authorizeRoute(trips, ["read"]).allowed, false);
  assertEquals(authorizeRoute(trips, ["read", "trip:start"]).allowed, true);
  const missing = authorizeRoute(null, ["read"]);
  assertEquals(missing.status, 404);
});

Deno.test("isUuid rejeita lixo", () => {
  assertEquals(isUuid("11111111-1111-4111-8111-111111111111"), true);
  assertEquals(isUuid("not-a-uuid"), false);
  assertEquals(isUuid(""), false);
});
