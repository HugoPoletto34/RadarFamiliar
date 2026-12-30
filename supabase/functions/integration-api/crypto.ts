export const TOKEN_PREFIX = "pino_";
export const ALLOWED_SCOPES = Object.freeze([
  "read",
  "location:read",
  "sharing:stop",
  "trip:start",
]);

export function isIntegrationTokenFormat(token: string): boolean {
  return typeof token === "string" &&
    token.startsWith(TOKEN_PREFIX) &&
    token.length > TOKEN_PREFIX.length + 16;
}

export async function hashToken(token: string): Promise<string> {
  const data = new TextEncoder().encode(token);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return [...new Uint8Array(digest)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function hasScope(scopes: string[], required: string): boolean {
  return Array.isArray(scopes) && scopes.includes(required);
}
