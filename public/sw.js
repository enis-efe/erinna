// Service Worker: zeigt Push-Erinnerungen an und öffnet die App beim Antippen.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  let data = {};
  try { data = event.data.json(); } catch { data = { title: "Erinna", body: event.data?.text() || "" }; }
  event.waitUntil(self.registration.showNotification(data.title || "Erinna", {
    body: data.body || "",
    icon: "/icon.svg",
    badge: "/icon.svg",
    tag: "erinna-digest",
    renotify: true,
    data: { url: data.url || "/" },
  }));
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  event.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    const open = all.find((c) => new URL(c.url).origin === self.location.origin);
    if (open) return open.focus();
    return self.clients.openWindow(event.notification.data?.url || "/");
  })());
});
