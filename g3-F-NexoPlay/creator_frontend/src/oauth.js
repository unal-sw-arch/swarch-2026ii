export const OAUTH_DESTINATION_KEY = "nexoplay.studio.oauth.destination";

export function studioDestination(value) {
  if (
    typeof value !== "string" ||
    !value.startsWith("/") ||
    value.includes("\\")
  )
    return "/videos";
  try {
    const url = new URL(value, "https://studio.invalid");
    if (
      url.origin !== "https://studio.invalid" ||
      !/^\/(?:videos(?:\/[^/]+)?|upload)\/?$/.test(url.pathname)
    )
      return "/videos";
    return url.pathname + url.search;
  } catch {
    return "/videos";
  }
}
