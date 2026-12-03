/* IyanZign offline shell: cache-first for static assets, network-first for feeds. */
"use strict";

const CACHE = "iyanzign-portal-v2";
const SHELL = [
  "./",
  "index.html",
  "bootstrap.js",
  "portal.js",
  "styles.css",
  "ish-install.sh",
  "manifest.json",
  "assets/logo.svg",
  "assets/icon-192.png",
  "assets/icon-512.png",
  "../feeds/apps.json",
  "../feeds/releases.json",
  "../feeds/catalogs.json",
  "../feeds/apps-nightly.json",
  "../feeds/appcast.xml",
];
const FEEDS = ["../feeds/apps.json", "../feeds/releases.json", "../feeds/catalogs.json", "../feeds/appcast.xml"]
  .map((name) => new URL(name, self.location.href).pathname);

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => cache.addAll(SHELL))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  const isFeed = FEEDS.includes(url.pathname);
  if (isFeed) {
    event.respondWith(
      fetch(request)
        .then((response) => {
          const copy = response.clone();
          caches.open(CACHE).then((cache) => cache.put(request, copy));
          return response;
        })
        .catch(() => caches.match(request))
    );
    return;
  }
  event.respondWith(
    caches.match(request).then((cached) => cached || fetch(request).then((response) => {
      if (response.ok) {
        const copy = response.clone();
        caches.open(CACHE).then((cache) => cache.put(request, copy));
      }
      return response;
    }))
  );
});