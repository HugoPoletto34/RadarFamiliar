// API HTTP de Integrações (tokens pino_). Não registra coordenadas.
import { createClient } from "npm:@supabase/supabase-js@2";
import { hashToken, isIntegrationTokenFormat } from "./crypto.ts";
import {
  authorizeRoute,
  CORS_HEADERS,
  isUuid,
  jsonResponse,
  mapRpcError,
  matchRoute,
  normalizePath,
  parseBearerToken,
} from "./http.ts";

type Admin = ReturnType<typeof createClient>;

type TokenContext = {
  tokenId: string;
  userId: string;
  name: string;
  scopes: string[];
  allowedGroupIds: string[] | null;
  expiresAt: string | null;
  displayName: string | null;
};

type ConsumeResult = {
  ok?: boolean;
  error?: string;
  token_id?: string;
  user_id?: string;
  name?: string;
  scopes?: string[];
  allowed_group_ids?: string[] | null;
  expires_at?: string | null;
  display_name?: string | null;
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }

  const url = new URL(req.url);
  const pathname = normalizePath(url.pathname);
  const route = matchRoute(req.method, pathname);
  if (!route) {
    return jsonResponse(
      { error: "not_found", message: "Rota não encontrada." },
      404,
    );
  }

  const admin = serviceClient();
  if (!admin) {
    return jsonResponse({ error: "internal", message: "Erro interno." }, 500);
  }

  try {
    const auth = await authenticate(admin, req);
    if ("error" in auth) {
      const extra = auth.error.status === 429
        ? { "Retry-After": "60" }
        : {};
      return jsonResponse(
        { error: auth.error.code, message: auth.error.message },
        auth.error.status,
        extra,
      );
    }

    const access = authorizeRoute(route, auth.scopes);
    if (!access.allowed) {
      logAccess(route.name, access.status, auth.tokenId);
      return jsonResponse(access.payload ?? { error: "forbidden" }, access.status);
    }

    const payload = await dispatch(admin, route, auth);
    logAccess(route.name, 200, auth.tokenId);
    return jsonResponse(payload as Record<string, unknown>);
  } catch (error) {
    const mapped = mapCaught(error);
    if (mapped.status >= 500) {
      console.error("integration_api_error", mapped.error);
    }
    logAccess(route.name, mapped.status);
    return jsonResponse(
      { error: mapped.error, message: mapped.message },
      mapped.status,
    );
  }
});

function serviceClient(): Admin | null {
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!url || !key) return null;
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

async function authenticate(
  admin: Admin,
  req: Request,
): Promise<TokenContext | { error: { status: number; code: string; message: string } }> {
  const raw = parseBearerToken(req.headers.get("Authorization"));
  if (!raw || !isIntegrationTokenFormat(raw)) {
    return {
      error: {
        status: 401,
        code: "unauthorized",
        message: "Token inválido ou ausente.",
      },
    };
  }

  let tokenHash: string;
  try {
    tokenHash = await hashToken(raw);
  } catch {
    return {
      error: {
        status: 401,
        code: "unauthorized",
        message: "Token inválido ou ausente.",
      },
    };
  }

  const { data, error } = await admin.rpc("integration_consume_token", {
    p_token_hash: tokenHash,
  });
  if (error) {
    return {
      error: {
        status: 401,
        code: "unauthorized",
        message: "Token inválido ou ausente.",
      },
    };
  }

  const consumed = (data ?? {}) as ConsumeResult;
  if (!consumed.ok) {
    if (consumed.error === "rate_limited") {
      return {
        error: {
          status: 429,
          code: "rate_limited",
          message: "Muitas requisições. Tente de novo em um minuto.",
        },
      };
    }
    const message = consumed.error === "revoked"
      ? "Token revogado."
      : consumed.error === "expired"
      ? "Token expirado."
      : "Token inválido ou ausente.";
    return {
      error: { status: 401, code: "unauthorized", message },
    };
  }

  const scopes = Array.isArray(consumed.scopes) ? consumed.scopes : [];
  const allowed = consumed.allowed_group_ids;
  return {
    tokenId: String(consumed.token_id ?? ""),
    userId: String(consumed.user_id ?? ""),
    name: String(consumed.name ?? ""),
    scopes,
    allowedGroupIds: Array.isArray(allowed) ? allowed.map(String) : null,
    expiresAt: consumed.expires_at ?? null,
    displayName: consumed.display_name ?? null,
  };
}

async function dispatch(
  admin: Admin,
  route: { name: string; params: Record<string, string> },
  auth: TokenContext,
): Promise<Record<string, unknown>> {
  const allowed = auth.allowedGroupIds;
  switch (route.name) {
    case "health":
      return {
        ok: true,
        displayName: auth.displayName,
        scopes: auth.scopes,
        expiresAt: auth.expiresAt,
        tokenName: auth.name,
      };
    case "listGroups":
      return {
        groups: await rpcRows(admin, "integration_list_groups", {
          p_user_id: auth.userId,
          p_allowed_group_ids: allowed,
        }).then((rows) => rows.map(mapGroup)),
      };
    case "listMembers": {
      const groupId = requireUuid(route.params.id);
      return {
        groupId,
        members: await rpcRows(admin, "integration_list_members", {
          p_user_id: auth.userId,
          p_group_id: groupId,
          p_allowed_group_ids: allowed,
        }).then((rows) => rows.map(mapMember)),
      };
    }
    case "listLocations": {
      const groupId = requireUuid(route.params.id);
      return {
        groupId,
        locations: await rpcRows(admin, "integration_group_locations", {
          p_user_id: auth.userId,
          p_group_id: groupId,
          p_allowed_group_ids: allowed,
        }).then((rows) => rows.map(mapLocation)),
      };
    }
    case "mySharing":
      return {
        sharing: await rpcRows(admin, "integration_my_sharing", {
          p_user_id: auth.userId,
          p_allowed_group_ids: allowed,
        }).then((rows) => rows.map(mapSharing)),
      };
    case "listFriends": {
      const rows = await rpcRows(admin, "integration_list_friends", {
        p_user_id: auth.userId,
      });
      return {
        friends: rows.filter((r) => r.kind === "friend").map(mapFriend),
        incoming: rows.filter((r) => r.kind === "incoming").map(mapFriend),
        outgoing: rows.filter((r) => r.kind === "outgoing").map(mapFriend),
      };
    }
    case "listInvites":
      return {
        invites: await rpcRows(admin, "integration_list_invites", {
          p_user_id: auth.userId,
        }).then((rows) => rows.map(mapInvite)),
      };
    case "stopGroupSharing": {
      const groupId = requireUuid(route.params.id);
      return await rpcJson(admin, "integration_stop_sharing", {
        p_user_id: auth.userId,
        p_group_id: groupId,
        p_allowed_group_ids: allowed,
      });
    }
    case "stopAllSharing":
      return await rpcJson(admin, "integration_stop_sharing", {
        p_user_id: auth.userId,
        p_group_id: null,
        p_allowed_group_ids: allowed,
      });
    default:
      throw notFound();
  }
}

async function rpcRows(
  admin: Admin,
  fn: string,
  params: Record<string, unknown>,
): Promise<Record<string, unknown>[]> {
  const { data, error } = await admin.rpc(fn, params);
  if (error) throw rpcError(error.message);
  if (!Array.isArray(data)) return [];
  return data as Record<string, unknown>[];
}

async function rpcJson(
  admin: Admin,
  fn: string,
  params: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const { data, error } = await admin.rpc(fn, params);
  if (error) throw rpcError(error.message);
  if (data && typeof data === "object" && !Array.isArray(data)) {
    return data as Record<string, unknown>;
  }
  return { ok: true };
}

function mapGroup(row: Record<string, unknown>) {
  return {
    id: row.group_id,
    name: row.name,
    kind: row.kind,
    role: row.role,
    sharingStatus: row.sharing_status,
    precision: row.precision,
    until: row.temporary_until,
  };
}

function mapMember(row: Record<string, unknown>) {
  return {
    userId: row.user_id,
    displayName: row.display_name,
    role: row.role,
    status: row.status,
  };
}

function mapLocation(row: Record<string, unknown>) {
  return {
    userId: row.user_id,
    displayName: row.display_name,
    role: row.role,
    status: row.status,
    precision: row.precision,
    lat: row.lat,
    lng: row.lng,
    accuracyM: row.accuracy_m,
    battery: row.battery,
    updatedAt: row.updated_at,
    ageSeconds: row.age_seconds,
  };
}

function mapSharing(row: Record<string, unknown>) {
  return {
    groupId: row.group_id,
    name: row.name,
    kind: row.kind,
    status: row.status,
    mode: row.mode,
    precision: row.precision,
    until: row.temporary_until,
    pausedUntil: row.paused_until,
  };
}

function mapFriend(row: Record<string, unknown>) {
  return {
    userId: row.user_id,
    displayName: row.display_name,
    kind: row.kind,
    createdAt: row.created_at,
  };
}

function mapInvite(row: Record<string, unknown>) {
  return {
    groupId: row.group_id,
    groupName: row.group_name,
    kind: row.kind,
    invitedBy: row.invited_by,
    invitedByName: row.invited_by_name,
    createdAt: row.created_at,
  };
}

function requireUuid(value: string | undefined): string {
  if (!value || !isUuid(value)) {
    const error = new Error("invalid_uuid");
    (error as Error & { status?: number }).status = 400;
    throw error;
  }
  return value;
}

function rpcError(message: string): Error {
  const mapped = mapRpcError(message);
  const error = new Error(mapped.message);
  Object.assign(error, { status: mapped.status, code: mapped.error });
  return error;
}

function notFound(): Error {
  const error = new Error("Rota não encontrada.");
  Object.assign(error, { status: 404, code: "not_found" });
  return error;
}

function mapCaught(error: unknown): {
  status: number;
  error: string;
  message: string;
} {
  if (error && typeof error === "object" && "status" in error) {
    const status = Number((error as { status?: number }).status) || 500;
    const code = (error as { code?: string }).code;
    const message = error instanceof Error ? error.message : "Erro interno.";
    if (status === 400) {
      return {
        status,
        error: code ?? "invalid_argument",
        message: message === "invalid_uuid"
          ? "Identificador inválido."
          : message,
      };
    }
    if (status === 404) {
      return { status, error: code ?? "not_found", message };
    }
    if (status < 500) {
      return { status, error: code ?? "invalid_argument", message };
    }
  }
  return { status: 500, error: "internal", message: "Erro interno." };
}

function logAccess(route: string, status: number, tokenId?: string) {
  console.log(JSON.stringify({
    event: "integration_api",
    route,
    status,
    tokenId: tokenId || undefined,
  }));
}
