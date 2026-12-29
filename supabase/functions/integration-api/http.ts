import { hasScope } from "./crypto.ts";

export type Route = {
  method: string;
  pattern: string;
  name: string;
  scope: string | null;
  params: Record<string, string>;
};

const ROUTES: Omit<Route, "params">[] = [
  { method: "GET", pattern: "/", name: "health", scope: null },
  { method: "GET", pattern: "/groups", name: "listGroups", scope: "read" },
  {
    method: "GET",
    pattern: "/groups/:id/members",
    name: "listMembers",
    scope: "read",
  },
  {
    method: "GET",
    pattern: "/groups/:id/locations",
    name: "listLocations",
    scope: "location:read",
  },
  {
    method: "GET",
    pattern: "/me/sharing",
    name: "mySharing",
    scope: "read",
  },
  { method: "GET", pattern: "/friends", name: "listFriends", scope: "read" },
  { method: "GET", pattern: "/invites", name: "listInvites", scope: "read" },
  {
    method: "POST",
    pattern: "/groups/:id/sharing/stop",
    name: "stopGroupSharing",
    scope: "sharing:stop",
  },
  {
    method: "POST",
    pattern: "/me/sharing/stop",
    name: "stopAllSharing",
    scope: "sharing:stop",
  },
  { method: "GET", pattern: "/contacts", name: "listContacts", scope: "read" },
  {
    method: "POST",
    pattern: "/places/search",
    name: "searchPlaces",
    scope: "trip:start",
  },
  { method: "POST", pattern: "/trips", name: "startTrip", scope: "trip:start" },
  {
    method: "GET",
    pattern: "/trips/current",
    name: "currentTrip",
    scope: "trip:start",
  },
  {
    method: "POST",
    pattern: "/trips/current/stop",
    name: "stopCurrentTrip",
    scope: null,
  },
];

const PREFIXES = [
  "/functions/v1/integration-api",
  "/integration-api",
];

export function parseBearerToken(header: string | null): string | null {
  if (typeof header !== "string") return null;
  const match = header.match(/^Bearer\s+(\S+)$/i);
  return match ? match[1] : null;
}

export function normalizePath(rawPath: string, originalUrl?: string): string {
  const source = rawPath || originalUrl || "/";
  let path = String(source).split("?")[0];
  for (const prefix of PREFIXES) {
    if (path === prefix) return "/";
    if (path.startsWith(`${prefix}/`)) {
      path = path.slice(prefix.length);
      break;
    }
  }
  path = path.replace(/\/+$/, "") || "/";
  if (!path.startsWith("/")) path = `/${path}`;
  return path;
}

export function matchRoute(method: string, pathname: string): Route | null {
  const verb = String(method || "GET").toUpperCase();
  const path = pathname.replace(/\/+$/, "") || "/";
  for (const route of ROUTES) {
    if (route.method !== verb) continue;
    const params = matchPattern(route.pattern, path);
    if (params) return { ...route, params };
  }
  return null;
}

export function matchPattern(
  pattern: string,
  path: string,
): Record<string, string> | null {
  const patternParts = pattern.split("/").filter(Boolean);
  const pathParts = path.split("/").filter(Boolean);
  if (patternParts.length !== pathParts.length) return null;
  const params: Record<string, string> = {};
  for (let i = 0; i < patternParts.length; i++) {
    const part = patternParts[i];
    if (part.startsWith(":")) {
      try {
        params[part.slice(1)] = decodeURIComponent(pathParts[i]);
      } catch {
        return null;
      }
    } else if (part !== pathParts[i]) {
      return null;
    }
  }
  return params;
}

export function authorizeRoute(
  route: Route | null,
  scopes: string[],
): {
  allowed: boolean;
  status: number;
  payload?: Record<string, unknown>;
} {
  if (!route) {
    return {
      allowed: false,
      status: 404,
      payload: { error: "not_found", message: "Rota não encontrada." },
    };
  }
  if (route.scope && !hasScope(scopes, route.scope)) {
    return {
      allowed: false,
      status: 403,
      payload: {
        error: "forbidden",
        message: `Este token não tem permissão de ${route.scope}.`,
        requiredScope: route.scope,
        scopes: Array.isArray(scopes) ? scopes : [],
      },
    };
  }
  return { allowed: true, status: 200 };
}

export function isUuid(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
    .test(value);
}

export const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Max-Age": "3600",
};

export function jsonResponse(
  body: Record<string, unknown> | unknown[],
  status = 200,
  extra: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...CORS_HEADERS,
      ...extra,
    },
  });
}

export function mapRpcError(message: string): {
  status: number;
  error: string;
  message: string;
} {
  const text = message.toLowerCase();
  if (text.includes("not_a_member") || text.includes("token_not_found")) {
    return {
      status: 404,
      error: "not_found",
      message: "Recurso não encontrado.",
    };
  }
  if (text.includes("not_authenticated")) {
    return {
      status: 401,
      error: "unauthorized",
      message: "Token inválido ou ausente.",
    };
  }
  if (text.includes("trip_active")) {
    return {
      status: 409,
      error: "trip_active",
      message: "Já existe uma viagem ou trajeto em andamento.",
    };
  }
  if (text.includes("not_a_contact")) {
    return {
      status: 400,
      error: "not_a_contact",
      message: "Só dá para compartilhar com contatos existentes.",
    };
  }
  return {
    status: 400,
    error: "invalid_argument",
    message: "Pedido inválido.",
  };
}
