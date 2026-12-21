// The server can send a localized JSON error or a non-JSON error page.
export async function responseError(response, fallback) {
  try {
    return (await response.json())?.error || fallback
  } catch {
    return fallback
  }
}
