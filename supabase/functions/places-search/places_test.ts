import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { searchPlaces } from "../_shared/places.ts";

Deno.test("autocomplete sem chave Google não consulta Nominatim", async () => {
  const result = await searchPlaces({
    query: "Rua Augusto dos Anjos",
    action: "autocomplete",
    apiKey: null,
  });
  assertEquals(result.provider, "nominatim");
  assertEquals(result.suggestions, []);
});

Deno.test("consulta curta não busca", async () => {
  const result = await searchPlaces({
    query: "Ru",
    action: "geocode",
    apiKey: null,
  });
  assertEquals(result.suggestions, []);
});
