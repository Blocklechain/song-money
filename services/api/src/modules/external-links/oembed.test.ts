import { describe, expect, it, vi } from "vitest";
import { enrichViaOEmbed } from "./oembed";

function jsonResponse(body: unknown, init?: { status?: number; contentType?: string }): Response {
  return new Response(JSON.stringify(body), {
    status: init?.status ?? 200,
    headers: { "content-type": init?.contentType ?? "application/json" },
  });
}

describe("enrichViaOEmbed (optional, keyless — SPEC §13)", () => {
  it("returns sanitized metadata on a well-formed response", async () => {
    const fetchImpl = vi.fn(async () =>
      jsonResponse({
        title: "My <b>Great</b> Song",
        author_name: "Some Artist",
        thumbnail_url: "https://i.example.com/a.jpg",
        html: "<iframe src='evil'></iframe>",
      }),
    );
    const meta = await enrichViaOEmbed("spotify", "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT", {
      fetchImpl: fetchImpl as unknown as typeof fetch,
    });
    expect(meta).not.toBeNull();
    expect(meta!.title).toBe("My Great Song"); // tags stripped
    expect(meta!.author).toBe("Some Artist");
    expect(meta!.thumbnailUrl).toBe("https://i.example.com/a.jpg");
    // The untrusted embed html is never surfaced.
    expect(meta as unknown as Record<string, unknown>).not.toHaveProperty("html");
  });

  it("drops a non-https thumbnail", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({ title: "T", thumbnail_url: "http://x/a.jpg" }));
    const meta = await enrichViaOEmbed("soundcloud", "https://soundcloud.com/a/b", {
      fetchImpl: fetchImpl as unknown as typeof fetch,
    });
    expect(meta!.thumbnailUrl).toBeNull();
  });

  it("falls back (null) when the fetch fails — never throws", async () => {
    const fetchImpl = vi.fn(async () => {
      throw new Error("network down");
    });
    const meta = await enrichViaOEmbed("spotify", "https://open.spotify.com/track/x", {
      fetchImpl: fetchImpl as unknown as typeof fetch,
    });
    expect(meta).toBeNull();
  });

  it("falls back (null) on a non-200 response", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({}, { status: 404 }));
    const meta = await enrichViaOEmbed("spotify", "https://open.spotify.com/track/x", {
      fetchImpl: fetchImpl as unknown as typeof fetch,
    });
    expect(meta).toBeNull();
  });

  it("falls back (null) on a non-JSON content-type", async () => {
    const fetchImpl = vi.fn(async () => new Response("<html></html>", { headers: { "content-type": "text/html" } }));
    const meta = await enrichViaOEmbed("spotify", "https://open.spotify.com/track/x", {
      fetchImpl: fetchImpl as unknown as typeof fetch,
    });
    expect(meta).toBeNull();
  });

  it("falls back (null) when no useful field is present", async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({ version: "1.0", type: "rich" }));
    const meta = await enrichViaOEmbed("spotify", "https://open.spotify.com/track/x", {
      fetchImpl: fetchImpl as unknown as typeof fetch,
    });
    expect(meta).toBeNull();
  });
});
