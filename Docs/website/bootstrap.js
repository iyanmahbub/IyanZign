/*
 * IyanZign portal runtime.
 *
 * Responsibilities:
 *   - resolve the hosting identity from the page, the URL, or the meta tag;
 *   - fetch the live release and its SHA-256 digest;
 *   - verify PKCS #12 identities, provisioning profiles, and packages locally;
 *   - produce over-the-air manifests without uploading signing material;
 *   - generate device enrollment profiles and package repository feeds.
 *
 * No credential, private key, package, or device attribute is transmitted.
 */
(function () {
  "use strict";

  const APP_NAME = "IyanZign";
  const DEFAULT_BUNDLE_ID = "com.iyanzign.app";
  const DEFAULT_REPOSITORY = "iyanmahbub/IyanZign";
  const IPA_ASSET_NAME = "IyanZign.ipa";
  const SUMS_ASSET_NAME = "SHA256SUMS";
  const API_ROOT = "https://api.github.com";
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();

  const $ = (id) => document.getElementById(id);
  const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));

  function text(value) {
    return value === undefined || value === null ? "" : String(value);
  }

  function escapeHtml(value) {
    return text(value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function bytesToHex(bytes) {
    return Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
  }

  function bytesToBase64(bytes) {
    let binary = "";
    const chunk = 0x8000;
    for (let index = 0; index < bytes.length; index += chunk) {
      binary += String.fromCharCode.apply(null, bytes.subarray(index, index + chunk));
    }
    return btoa(binary);
  }

  function base64ToBytes(value) {
    const binary = atob(value.replace(/\s+/g, ""));
    const bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index += 1) {
      bytes[index] = binary.charCodeAt(index);
    }
    return bytes;
  }

  function concatBytes(...arrays) {
    const length = arrays.reduce((total, array) => total + array.length, 0);
    const result = new Uint8Array(length);
    let offset = 0;
    for (const array of arrays) {
      result.set(array, offset);
      offset += array.length;
    }
    return result;
  }

  function formatBytes(bytes) {
    if (!Number.isFinite(bytes) || bytes <= 0) {
      return "—";
    }
    const units = ["bytes", "KB", "MB", "GB"];
    const exponent = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
    const value = bytes / 1024 ** exponent;
    return `${value.toFixed(exponent === 0 ? 0 : 1)} ${units[exponent]}`;
  }

  function formatDate(value) {
    if (!value) {
      return "—";
    }
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) {
      return "—";
    }
    return new Intl.DateTimeFormat(undefined, { dateStyle: "medium" }).format(date);
  }

  function randomUuid() {
    if (crypto.randomUUID) {
      return crypto.randomUUID();
    }
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    const hex = bytesToHex(bytes);
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
  }

  function readFile(file) {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onerror = () => reject(new Error(`Unable to read ${file.name}.`));
      reader.onload = () => resolve(new Uint8Array(reader.result));
      reader.readAsArrayBuffer(file);
    });
  }

  function downloadBlob(name, content, type) {
    const blob = content instanceof Blob ? content : new Blob([content], { type });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement("a");
    anchor.href = url;
    anchor.download = name;
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    window.setTimeout(() => {
      if (typeof URL.revokeObjectURL === "function") {
        URL.revokeObjectURL(url);
      }
    }, 1500);
    return url;
  }

  async function copyText(value, button) {
    const original = button ? button.textContent : "";
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(value);
      } else {
        const area = document.createElement("textarea");
        area.value = value;
        area.setAttribute("readonly", "");
        area.style.position = "fixed";
        area.style.opacity = "0";
        document.body.appendChild(area);
        area.select();
        document.execCommand("copy");
        area.remove();
      }
      if (button) {
        button.textContent = "Copied";
        window.setTimeout(() => { button.textContent = original; }, 1600);
      }
      return true;
    } catch (error) {
      if (button) {
        button.textContent = "Copy failed";
        window.setTimeout(() => { button.textContent = original; }, 1600);
      }
      return false;
    }
  }

  function setStatus(element, message, kind = "") {
    if (!element) {
      return;
    }
    element.textContent = message;
    element.className = `status${kind ? ` ${kind}` : ""}`;
  }

  function plistEscape(value) {
    return text(value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
  }

  function plistString(value) {
    return `<string>${plistEscape(value)}</string>`;
  }

  function plistKey(key) {
    return `\t<key>${plistEscape(key)}</key>`;
  }

  function isValidHttpsUrl(value) {
    try {
      const url = new URL(value);
      return url.protocol === "https:" && Boolean(url.hostname);
    } catch (error) {
      return false;
    }
  }

  function isSha256(value) {
    return /^[a-f0-9]{64}$/i.test(value);
  }

  function isVersion(value) {
    return /^\d+(\.\d+){0,2}([.-][0-9A-Za-z.-]+)?$/.test(value);
  }

  function isBundleIdentifier(value) {
    return /^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/.test(value);
  }

  /* ------------------------------------------------------------------ *
   * Repository identity
   * ------------------------------------------------------------------ */

  function resolveRepository() {
    const meta = document.querySelector('meta[name="repository"]');
    const fallback = (meta && meta.content.trim()) || DEFAULT_REPOSITORY;
    const query = new URLSearchParams(window.location.search).get("repository");
    if (query && /^[^/\s]+\/[^/\s]+$/.test(query)) {
      return query;
    }
    const host = window.location.hostname.toLowerCase();
    const segments = window.location.pathname.split("/").filter(Boolean);
    if (host === "github.com" && segments.length >= 2) {
      return `${segments[0]}/${segments[1].replace(/\.git$/, "")}`;
    }
    if (host.endsWith(".github.io")) {
      const owner = host.slice(0, -".github.io".length);
      const repository = segments[0] || fallback.split("/")[1];
      if (owner && repository) {
        return `${owner}/${repository}`;
      }
    }
    return fallback;
  }

  function repositoryUrls(repository) {
    const [owner, name] = repository.split("/");
    const encoded = `${encodeURIComponent(owner)}/${encodeURIComponent(name)}`;
    return {
      slug: repository,
      owner,
      name,
      api: `${API_ROOT}/repos/${encoded}`,
      html: `https://github.com/${encoded}`,
      pages: `https://${owner.toLowerCase()}.github.io/${name}/`,
      releases: `https://github.com/${encoded}/releases`,
    };
  }

  function applyIdentity(urls) {
    const installShell = `curl -fsSL ${urls.pages}website/install.sh | bash`;
    const installPowerShell = `irm ${urls.pages}website/install.ps1 | iex`;
    const values = {
      "repository-link": urls.html,
      "release-notes-link": urls.releases,
      "unix-command": installShell,
      "windows-command": installPowerShell,
    };
    for (const [id, value] of Object.entries(values)) {
      const element = $(id);
      if (!element) {
        continue;
      }
      if (element.tagName === "A") {
        element.href = value;
      } else {
        element.textContent = value;
      }
    }
    const download = $("download-ipa");
    if (download && !download.dataset.resolved) {
      download.href = `${urls.releases}/latest`;
    }
    document.querySelectorAll('a[href^="https://github.com/"]').forEach((anchor) => {
      const suffix = anchor.href.replace(/^https:\/\/github\.com\/[^/]+\/[^/]+/, "");
      anchor.href = `${urls.html}${suffix}`;
    });
  }

  /* ------------------------------------------------------------------ *
   * Live release
   * ------------------------------------------------------------------ */

  async function fetchJson(url) {
    const response = await fetch(url, {
      headers: { Accept: "application/vnd.github+json" },
      credentials: "omit",
    });
    if (!response.ok) {
      throw new Error(`Release service returned HTTP ${response.status}.`);
    }
    return response.json();
  }

  function digestFromAsset(asset) {
    if (!asset || !asset.digest) {
      return "";
    }
    const match = String(asset.digest).match(/^sha256:([a-f0-9]{64})$/i);
    return match ? match[1].toLowerCase() : "";
  }

  function digestFromSums(body, assetName) {
    const lines = text(body).split(/\r?\n/);
    for (const line of lines) {
      const match = line.trim().match(/^([a-f0-9]{64})\s+[* ]?(.+)$/i);
      if (match && match[2].trim() === assetName) {
        return match[1].toLowerCase();
      }
    }
    for (const line of lines) {
      const match = line.trim().match(/^([a-f0-9]{64})\s+/i);
      if (match && line.includes(assetName)) {
        return match[1].toLowerCase();
      }
    }
    return "";
  }

  async function resolveRelease(urls) {
    const release = await fetchJson(`${urls.api}/releases/latest`);
    const assets = Array.isArray(release.assets) ? release.assets : [];
    const ipa = assets.find((asset) => asset.name === IPA_ASSET_NAME)
      || assets.find((asset) => /\.ipa$/i.test(asset.name || ""));
    const sums = assets.find((asset) => asset.name === SUMS_ASSET_NAME);
    let checksum = digestFromAsset(ipa);
    let checksumSource = checksum ? "the release asset digest" : "";
    if (!checksum && sums && sums.browser_download_url) {
      const response = await fetch(sums.browser_download_url, { credentials: "omit" });
      if (response.ok) {
        checksum = digestFromSums(await response.text(), ipa ? ipa.name : IPA_ASSET_NAME);
        if (checksum) {
          checksumSource = SUMS_ASSET_NAME;
        }
      }
    }
    return {
      tag: text(release.tag_name),
      version: text(release.tag_name).replace(/^v/, "") || text(release.name),
      name: text(release.name || release.tag_name),
      publishedAt: release.published_at || release.created_at || "",
      notesUrl: text(release.html_url) || urls.releases,
      ipa,
      checksum,
      checksumSource,
      sums,
    };
  }

  function renderRelease(release, urls) {
    $("release-version").textContent = release.version || "Unavailable";
    $("release-date").textContent = formatDate(release.publishedAt);
    $("release-size").textContent = release.ipa ? formatBytes(Number(release.ipa.size)) : "Not published";
    $("release-checksum").textContent = release.checksum || "Not published";
    const download = $("download-ipa");
    if (release.ipa && release.ipa.browser_download_url) {
      download.href = release.ipa.browser_download_url;
      download.dataset.resolved = "true";
      download.setAttribute("download", "");
    }
    const notes = $("release-notes-link");
    if (release.notesUrl) {
      notes.href = release.notesUrl;
    }
    const copy = $("copy-checksum");
    if (release.checksum) {
      copy.disabled = false;
      copy.onclick = () => copyText(release.checksum, copy);
      setStatus($("release-status"), `Verified from ${urls.slug}: ${release.ipa ? release.ipa.name : IPA_ASSET_NAME} is the current package. Checksum source: ${release.checksumSource}.`, "success");
    } else {
      copy.disabled = true;
      setStatus($("release-status"), `${release.name || "The latest release"} is available, but no SHA-256 digest is published for the package. Download the checksum file from the release page.`, "warning");
    }
    const bundleVersion = $("bundle-version");
    if (release.version && /^\d+(\.\d+){0,2}/.test(release.version)) {
      bundleVersion.value = release.version;
    }
    const versionInput = $("version-number");
    if (release.version && !versionInput.value) {
      versionInput.value = release.version;
    }
  }

  async function loadRelease(urls) {
    try {
      const release = await resolveRelease(urls);
      renderRelease(release, urls);
    } catch (error) {
      setStatus($("release-status"), `${error.message} The release page remains available; verify the checksum there before installing.`, "error");
      $("release-version").textContent = "Unavailable";
    }
  }

  /* ------------------------------------------------------------------ *
   * Tabs and command actions
   * ------------------------------------------------------------------ */

  function activateTab(name, focus = false) {
    $$(".tab-button").forEach((button) => {
      const selected = button.dataset.tab === name;
      button.setAttribute("aria-selected", String(selected));
      button.tabIndex = selected ? 0 : -1;
      if (selected && focus) {
        button.focus();
      }
    });
    $$(".tab-panel").forEach((panel) => {
      panel.classList.toggle("active", panel.id === `tab-${name}`);
    });
  }

  function initTabs() {
    const buttons = $$(".tab-button");
    buttons.forEach((button, index) => {
      button.addEventListener("click", () => activateTab(button.dataset.tab));
      button.addEventListener("keydown", (event) => {
        let target = null;
        if (event.key === "ArrowRight") {
          target = buttons[(index + 1) % buttons.length];
        } else if (event.key === "ArrowLeft") {
          target = buttons[(index - 1 + buttons.length) % buttons.length];
        } else if (event.key === "Home") {
          target = buttons[0];
        } else if (event.key === "End") {
          target = buttons[buttons.length - 1];
        }
        if (target) {
          event.preventDefault();
          activateTab(target.dataset.tab, true);
        }
      });
    });
  }

  function initCommands() {
    const unix = $("copy-unix");
    const windows = $("copy-windows");
    if (unix) {
      unix.addEventListener("click", () => copyText($("unix-command").textContent, unix));
    }
    if (windows) {
      windows.addEventListener("click", () => copyText($("windows-command").textContent, windows));
    }
  }

  /* ------------------------------------------------------------------ *
   * ASN.1 DER reader
   * ------------------------------------------------------------------ */

  function readDer(bytes, offset = 0) {
    if (offset + 2 > bytes.length) {
      throw new Error("Truncated DER value.");
    }
    const start = offset;
    const first = bytes[offset];
    offset += 1;
    const tagClass = first >> 6;
    const constructed = (first & 0x20) !== 0;
    let tag = first & 0x1f;
    if (tag === 0x1f) {
      tag = 0;
      let byte;
      do {
        if (offset >= bytes.length) {
          throw new Error("Truncated DER tag.");
        }
        byte = bytes[offset];
        offset += 1;
        tag = tag * 128 + (byte & 0x7f);
      } while (byte & 0x80);
    }
    if (offset >= bytes.length) {
      throw new Error("Truncated DER length.");
    }
    let length = bytes[offset];
    offset += 1;
    if (length & 0x80) {
      const count = length & 0x7f;
      if (count === 0) {
        throw new Error("Indefinite lengths are not valid DER.");
      }
      if (offset + count > bytes.length) {
        throw new Error("Truncated DER length octets.");
      }
      length = 0;
      for (let index = 0; index < count; index += 1) {
        length = length * 256 + bytes[offset + index];
      }
      offset += count;
    }
    const valueStart = offset;
    const end = valueStart + length;
    if (end > bytes.length) {
      throw new Error("DER value exceeds the available bytes.");
    }
    return {
      tagClass,
      constructed,
      tag,
      start,
      valueStart,
      end,
      headerLength: valueStart - start,
      value: bytes.subarray(valueStart, end),
      bytes: bytes.subarray(start, end),
    };
  }

  function derChildrenOf(bytes, node) {
    const children = [];
    let offset = node.valueStart;
    while (offset < node.end) {
      const child = readDer(bytes, offset);
      children.push(child);
      offset = child.end;
    }
    return children;
  }

  function derExpect(node, tag, tagClass = 0) {
    if (!node || node.tag !== tag || node.tagClass !== tagClass) {
      throw new Error(`Unexpected DER structure (expected tag ${tagClass}:${tag}).`);
    }
    return node;
  }

  function derSequence(bytes, node) {
    derExpect(node, 16);
    return derChildrenOf(bytes, node);
  }

  function derOid(node) {
    derExpect(node, 6);
    const bytes = node.value;
    if (!bytes.length) {
      return "";
    }
    const parts = [Math.floor(bytes[0] / 40), bytes[0] % 40];
    let value = 0;
    for (let index = 1; index < bytes.length; index += 1) {
      value = value * 128 + (bytes[index] & 0x7f);
      if (!(bytes[index] & 0x80)) {
        parts.push(value);
        value = 0;
      }
    }
    return parts.join(".");
  }

  function derInteger(node) {
    derExpect(node, 2);
    let value = 0;
    for (const byte of node.value) {
      value = value * 256 + byte;
    }
    return value;
  }

  function derString(node) {
    const bytes = node.value;
    switch (node.tag) {
      case 12: // UTF8String
        return decoder.decode(bytes);
      case 22: // IA5String
      case 25: // GeneralString
      case 26: // UniversalString (ASCII subset only)
        return String.fromCharCode(...bytes);
      case 19: // PrintableString
      case 20: // TeletexString
        return decoder.decode(bytes);
      case 30: {
        let result = "";
        for (let index = 0; index + 1 < bytes.length; index += 2) {
          result += String.fromCharCode(bytes[index] * 256 + bytes[index + 1]);
        }
        return result;
      }
      default:
        return decoder.decode(bytes);
    }
  }

  function derTime(node) {
    const value = derString(node).replace(/[^\d]/g, "");
    let match = value.match(/^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?Z?$/);
    if (match) {
      const year = Number(match[1]);
      const fullYear = year >= 50 ? 1900 + year : 2000 + year;
      return new Date(Date.UTC(fullYear, Number(match[2]) - 1, Number(match[3]), Number(match[4]), Number(match[5]), Number(match[6] || 0)));
    }
    match = value.match(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?Z?$/);
    if (match) {
      return new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]), Number(match[4]), Number(match[5]), Number(match[6] || 0)));
    }
    const parsed = new Date(derString(node));
    return Number.isNaN(parsed.getTime()) ? null : parsed;
  }

  /* ------------------------------------------------------------------ *
   * PKCS #12 key derivation and decryption
   * ------------------------------------------------------------------ */

  async function digest(name, data) {
    return new Uint8Array(await crypto.subtle.digest(name, data));
  }

  async function hmac(name, key, data) {
    const cryptoKey = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: name }, false, ["sign"]);
    return new Uint8Array(await crypto.subtle.sign("HMAC", cryptoKey, data));
  }

  function pkcs12Password(password) {
    const chars = Array.from(text(password));
    const bytes = new Uint8Array(chars.length * 2 + 2);
    chars.forEach((char, index) => {
      const code = char.codePointAt(0);
      const unit = code > 0xffff ? 0xfffd : code;
      bytes[index * 2] = (unit >> 8) & 0xff;
      bytes[index * 2 + 1] = unit & 0xff;
    });
    return bytes;
  }

  function decodePkcs12Password(bytes) {
    let result = "";
    for (let index = 0; index + 1 < bytes.length; index += 2) {
      const code = bytes[index] * 256 + bytes[index + 1];
      if (code === 0) {
        break;
      }
      result += String.fromCharCode(code);
    }
    return result;
  }

  function repeatToLength(source, length) {
    if (!length) {
      return new Uint8Array(0);
    }
    if (!source.length) {
      return new Uint8Array(length);
    }
    const result = new Uint8Array(length);
    for (let index = 0; index < length; index += 1) {
      result[index] = source[index % source.length];
    }
    return result;
  }

  function addOneModulo(block, addition) {
    let carry = 1;
    for (let index = block.length - 1; index >= 0; index -= 1) {
      const sum = block[index] + addition[index] + carry;
      block[index] = sum & 0xff;
      carry = sum >> 8;
    }
  }

  async function pkcs12Kdf(passwordBytes, salt, id, iterations, needed, hashName = "SHA-1") {
    const u = hashName === "SHA-1" ? 20 : 32;
    const v = 64;
    const d = new Uint8Array(v).fill(id);
    const s = repeatToLength(salt, v * Math.ceil(salt.length / v));
    const p = repeatToLength(passwordBytes, v * Math.ceil(passwordBytes.length / v));
    const block = concatBytes(s, p);
    const output = new Uint8Array(needed);
    let produced = 0;
    while (produced < needed) {
      let a = concatBytes(d, block);
      for (let round = 0; round < iterations; round += 1) {
        a = await digest(hashName, a);
      }
      const take = Math.min(u, needed - produced);
      output.set(a.subarray(0, take), produced);
      produced += take;
      if (produced >= needed) {
        break;
      }
      const b = repeatToLength(a, v);
      for (let offset = 0; offset < block.length; offset += v) {
        addOneModulo(block.subarray(offset, offset + v), b);
      }
    }
    return output;
  }

  const DES_PC1 = [
    57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18,
    10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36,
    63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22,
    14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4,
  ];
  const DES_PC2 = [
    14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10,
    23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2,
    41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48,
    44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32,
  ];
  const DES_SHIFTS = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1];
  const DES_IP = [
    58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4,
    62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8,
    57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3,
    61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7,
  ];
  const DES_FP = [
    40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31,
    38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29,
    36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27,
    34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25,
  ];
  const DES_E = [
    32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9,
    8, 9, 10, 11, 12, 13, 12, 13, 14, 15, 16, 17,
    16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25,
    24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1,
  ];
  const DES_P = [
    16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26,
    5, 18, 31, 10, 2, 8, 24, 14, 32, 27, 3, 9,
    19, 13, 30, 6, 22, 11, 4, 25,
  ];
  const DES_SBOX = [
    [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8, 4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13],
    [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5, 0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9],
    [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1, 13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12],
    [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9, 10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14],
    [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6, 4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3],
    [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8, 9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13],
    [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6, 1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12],
    [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2, 7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11],
  ];

  function permute(input, table, inputBits) {
    const output = new Uint8Array(Math.ceil(table.length / 8));
    for (let index = 0; index < table.length; index += 1) {
      const source = table[index] - 1;
      const bit = (input[Math.floor(source / 8)] >> (7 - (source % 8))) & 1;
      output[Math.floor(index / 8)] |= bit << (7 - (index % 8));
    }
    return { bytes: output, bits: table.length, inputBits };
  }

  function bytesToBits(bytes) {
    const bits = [];
    for (const byte of bytes) {
      for (let bit = 7; bit >= 0; bit -= 1) {
        bits.push((byte >> bit) & 1);
      }
    }
    return bits;
  }

  function bitsToBytes(bits) {
    const bytes = new Uint8Array(Math.ceil(bits.length / 8));
    bits.forEach((bit, index) => {
      bytes[Math.floor(index / 8)] |= bit << (7 - (index % 8));
    });
    return bytes;
  }

  function permuteBits(bits, table) {
    return table.map((position) => bits[position - 1]);
  }

  function rotateLeft(bits, amount) {
    return bits.slice(amount).concat(bits.slice(0, amount));
  }

  function desSubkeys(key) {
    const keyBits = bytesToBits(key);
    const permuted = permuteBits(keyBits, DES_PC1);
    let left = permuted.slice(0, 28);
    let right = permuted.slice(28);
    const subkeys = [];
    for (let round = 0; round < 16; round += 1) {
      left = rotateLeft(left, DES_SHIFTS[round]);
      right = rotateLeft(right, DES_SHIFTS[round]);
      subkeys.push(bitsToBytes(permuteBits(left.concat(right), DES_PC2)));
    }
    return subkeys;
  }

  function desRound(left, right, subkey) {
    const expanded = permuteBits(right, DES_E);
    const mixed = expanded.map((bit, index) => bit ^ ((subkey[Math.floor(index / 8)] >> (7 - (index % 8))) & 1));
    const substituted = [];
    for (let box = 0; box < 8; box += 1) {
      const chunk = mixed.slice(box * 6, box * 6 + 6);
      const row = chunk[0] * 2 + chunk[5];
      const column = chunk[1] * 8 + chunk[2] * 4 + chunk[3] * 2 + chunk[4];
      const value = DES_SBOX[box][row * 16 + column];
      for (let bit = 3; bit >= 0; bit -= 1) {
        substituted.push((value >> bit) & 1);
      }
    }
    const permuted = permuteBits(substituted, DES_P);
    return right.concat(left.map((bit, index) => bit ^ permuted[index]));
  }

  function desBlock(block, subkeys, decrypting) {
    const permuted = permuteBits(bytesToBits(block), DES_IP);
    let state = permuted;
    const order = decrypting ? [...subkeys].reverse() : subkeys;
    for (let round = 0; round < 16; round += 1) {
      const left = state.slice(0, 32);
      const right = state.slice(32);
      state = desRound(left, right, order[round]);
    }
    const combined = state.slice(32).concat(state.slice(0, 32));
    return bitsToBytes(permuteBits(combined, DES_FP)).subarray(0, 8);
  }

  function tripleDesKeys(key) {
    if (key.length === 16) {
      return [key.subarray(0, 8), key.subarray(8, 16), key.subarray(0, 8)];
    }
    if (key.length === 24) {
      return [key.subarray(0, 8), key.subarray(8, 16), key.subarray(16, 24)];
    }
    throw new Error("Unsupported triple-DES key length.");
  }

  function tripleDesCbcDecrypt(key, iv, data) {
    if (data.length % 8 !== 0) {
      throw new Error("Triple-DES ciphertext is not block aligned.");
    }
    const [k1, k2, k3] = tripleDesKeys(key).map((part) => desSubkeys(part));
    const output = new Uint8Array(data.length);
    let previous = iv;
    for (let offset = 0; offset < data.length; offset += 8) {
      const block = data.subarray(offset, offset + 8);
      const step1 = desBlock(block, k3, true);
      const step2 = desBlock(step1, k2, false);
      const step3 = desBlock(step2, k1, true);
      for (let index = 0; index < 8; index += 1) {
        output[offset + index] = step3[index] ^ previous[index];
      }
      previous = block;
    }
    return output;
  }

  function rc4(key, data) {
    const state = new Uint8Array(256);
    for (let index = 0; index < 256; index += 1) {
      state[index] = index;
    }
    let j = 0;
    for (let index = 0; index < 256; index += 1) {
      j = (j + state[index] + key[index % key.length]) & 0xff;
      [state[index], state[j]] = [state[j], state[index]];
    }
    const output = new Uint8Array(data.length);
    let i = 0;
    j = 0;
    for (let index = 0; index < data.length; index += 1) {
      i = (i + 1) & 0xff;
      j = (j + state[i]) & 0xff;
      [state[i], state[j]] = [state[j], state[i]];
      output[index] = data[index] ^ state[(state[i] + state[j]) & 0xff];
    }
    return output;
  }

  const RC2_TABLE = new Uint8Array([
    217, 120, 249, 196, 25, 221, 181, 237, 40, 233, 253, 121, 74, 160, 216, 157,
    198, 126, 55, 131, 43, 118, 83, 142, 98, 76, 100, 136, 68, 139, 251, 162,
    23, 154, 89, 245, 135, 179, 79, 19, 97, 69, 109, 141, 9, 129, 125, 50,
    189, 143, 64, 235, 134, 183, 123, 11, 240, 149, 33, 34, 92, 107, 78, 130,
    84, 214, 101, 147, 206, 96, 178, 28, 115, 86, 192, 20, 167, 140, 241, 220,
    18, 117, 202, 31, 59, 190, 228, 209, 66, 61, 212, 48, 163, 60, 182, 38,
    111, 191, 14, 218, 70, 105, 7, 87, 39, 242, 29, 155, 188, 148, 67, 3,
    248, 17, 199, 246, 144, 239, 62, 231, 6, 195, 213, 47, 200, 102, 30, 215,
    8, 232, 234, 222, 128, 82, 238, 247, 132, 170, 114, 172, 53, 77, 106, 42,
    150, 26, 210, 113, 90, 21, 73, 116, 75, 159, 208, 94, 4, 24, 164, 236,
    194, 224, 65, 110, 15, 81, 203, 204, 36, 145, 175, 80, 161, 244, 112, 57,
    153, 124, 58, 133, 35, 184, 180, 122, 252, 2, 54, 91, 37, 85, 151, 49,
    45, 93, 250, 152, 227, 138, 146, 174, 5, 223, 41, 16, 103, 108, 186, 201,
    211, 0, 230, 207, 225, 158, 168, 44, 99, 22, 1, 63, 88, 226, 137, 169,
    13, 56, 52, 27, 171, 51, 255, 176, 187, 72, 12, 95, 185, 177, 205, 46,
    197, 243, 219, 71, 229, 165, 156, 119, 10, 166, 32, 104, 254, 127, 193, 173,
  ]);

  function rc2RotateLeft(value, shift) {
    return (((value << shift) & 0xffff) | (value >> (16 - shift))) & 0xffff;
  }

  function rc2RotateRight(value, shift) {
    return ((value >> shift) | (value << (16 - shift))) & 0xffff;
  }

  function rc2ExpandKey(key, effectiveBits) {
    const keyBytes = key.length;
    const expanded = new Uint8Array(128);
    expanded.set(key);
    for (let index = keyBytes; index < 128; index += 1) {
      expanded[index] = RC2_TABLE[(expanded[index - 1] + expanded[index - keyBytes]) & 0xff];
    }
    const octets = Math.ceil(effectiveBits / 8);
    const mask = (1 << (8 - (octets * 8 - effectiveBits))) - 1;
    expanded[128 - octets] = RC2_TABLE[expanded[128 - octets] & mask];
    for (let index = 127 - octets; index >= 0; index -= 1) {
      expanded[index] = RC2_TABLE[expanded[index + 1] ^ expanded[index + octets]];
    }
    const schedule = new Uint16Array(64);
    for (let index = 0; index < 64; index += 1) {
      schedule[index] = expanded[index * 2] + expanded[index * 2 + 1] * 256;
    }
    return schedule;
  }

  function rc2DecryptBlock(schedule, block) {
    const words = [0, 1, 2, 3].map((index) => block[index * 2] + block[index * 2 + 1] * 256);
    let cursor = 63;
    const unmix = () => {
      words[3] = rc2RotateRight(words[3], 5);
      words[3] = (words[3] - (schedule[cursor] + (words[2] & words[1]) + (~words[2] & words[0]))) & 0xffff;
      cursor -= 1;
      words[2] = rc2RotateRight(words[2], 3);
      words[2] = (words[2] - (schedule[cursor] + (words[1] & words[0]) + (~words[1] & words[3]))) & 0xffff;
      cursor -= 1;
      words[1] = rc2RotateRight(words[1], 2);
      words[1] = (words[1] - (schedule[cursor] + (words[0] & words[3]) + (~words[0] & words[2]))) & 0xffff;
      cursor -= 1;
      words[0] = rc2RotateRight(words[0], 1);
      words[0] = (words[0] - (schedule[cursor] + (words[3] & words[2]) + (~words[3] & words[1]))) & 0xffff;
      cursor -= 1;
    };
    const unmash = () => {
      words[3] = (words[3] - schedule[words[2] & 63]) & 0xffff;
      words[2] = (words[2] - schedule[words[1] & 63]) & 0xffff;
      words[1] = (words[1] - schedule[words[0] & 63]) & 0xffff;
      words[0] = (words[0] - schedule[words[3] & 63]) & 0xffff;
    };
    for (let round = 0; round < 5; round += 1) {
      unmix();
    }
    unmash();
    for (let round = 0; round < 6; round += 1) {
      unmix();
    }
    unmash();
    for (let round = 0; round < 5; round += 1) {
      unmix();
    }
    const output = new Uint8Array(8);
    words.forEach((word, index) => {
      output[index * 2] = word & 0xff;
      output[index * 2 + 1] = word >> 8;
    });
    return output;
  }

  function rc2CbcDecrypt(key, iv, data, effectiveBits) {
    if (data.length % 8 !== 0) {
      throw new Error("RC2 ciphertext is not block aligned.");
    }
    const schedule = rc2ExpandKey(key, effectiveBits);
    const output = new Uint8Array(data.length);
    let previous = iv;
    for (let offset = 0; offset < data.length; offset += 8) {
      const block = data.subarray(offset, offset + 8);
      const plain = rc2DecryptBlock(schedule, block);
      for (let index = 0; index < 8; index += 1) {
        output[offset + index] = plain[index] ^ previous[index];
      }
      previous = block;
    }
    return output;
  }

  function stripPadding(bytes, blockSize) {
    if (!bytes.length) {
      return bytes;
    }
    const padding = bytes[bytes.length - 1];
    if (padding < 1 || padding > blockSize || padding > bytes.length) {
      throw new Error("Invalid block padding. The password may be incorrect or the file may be damaged.");
    }
    for (let index = bytes.length - padding; index < bytes.length; index += 1) {
      if (bytes[index] !== padding) {
        throw new Error("Invalid block padding. The password may be incorrect or the file may be damaged.");
      }
    }
    return bytes.subarray(0, bytes.length - padding);
  }

  const PBE_OIDS = {
    "1.2.840.113549.1.12.1.1": { type: "rc4", keyLength: 16, name: "SHA-1 + 128-bit RC4" },
    "1.2.840.113549.1.12.1.2": { type: "rc4", keyLength: 5, name: "SHA-1 + 40-bit RC4" },
    "1.2.840.113549.1.12.1.3": { type: "3des", keyLength: 24, name: "SHA-1 + 3-key triple-DES" },
    "1.2.840.113549.1.12.1.4": { type: "3des", keyLength: 16, name: "SHA-1 + 2-key triple-DES" },
    "1.2.840.113549.1.12.1.5": { type: "rc2", keyLength: 16, effectiveBits: 128, name: "SHA-1 + 128-bit RC2" },
    "1.2.840.113549.1.12.1.6": { type: "rc2", keyLength: 5, effectiveBits: 40, name: "SHA-1 + 40-bit RC2" },
  };

  const AES_OIDS = {
    "2.16.840.1.101.3.4.1.2": { length: 16, name: "AES-128-CBC" },
    "2.16.840.1.101.3.4.1.22": { length: 24, name: "AES-192-CBC" },
    "2.16.840.1.101.3.4.1.42": { length: 32, name: "AES-256-CBC" },
  };

  const PRF_OIDS = {
    "1.2.840.113549.2.7": "SHA-1",
    "1.2.840.113549.2.8": "SHA-224",
    "1.2.840.113549.2.9": "SHA-256",
    "1.2.840.113549.2.10": "SHA-384",
    "1.2.840.113549.2.11": "SHA-512",
    "1.3.14.3.2.26": "SHA-1",
  };

  const DIGEST_OIDS = {
    "1.3.14.3.2.26": "SHA-1",
    "2.16.840.1.101.3.4.2.1": "SHA-256",
    "2.16.840.1.101.3.4.2.2": "SHA-384",
    "2.16.840.1.101.3.4.2.3": "SHA-512",
    "2.16.840.1.101.3.4.2.4": "SHA-224",
  };

  async function pbkdf2(passwordBytes, salt, iterations, length, hashName) {
    const key = await crypto.subtle.importKey("raw", passwordBytes, "PBKDF2", false, ["deriveBits"]);
    const bits = await crypto.subtle.deriveBits({ name: "PBKDF2", salt, iterations, hash: hashName }, key, length * 8);
    return new Uint8Array(bits);
  }

  async function decryptPbe(algorithmOid, parameters, passwordBytes, ciphertext) {
    const spec = PBE_OIDS[algorithmOid];
    if (!spec) {
      throw new Error("Unsupported PKCS #12 encryption algorithm.");
    }
    const params = derSequence(parameters.bytes, readDer(parameters.bytes));
    const salt = params[0].value;
    const iterations = derInteger(params[1]);
    const key = await pkcs12Kdf(passwordBytes, salt, 1, iterations, spec.keyLength);
    if (spec.type === "rc4") {
      return { plaintext: rc4(key, ciphertext), algorithm: spec.name };
    }
    const iv = await pkcs12Kdf(passwordBytes, salt, 2, iterations, 8);
    if (spec.type === "rc2") {
      const plain = rc2CbcDecrypt(key, iv, ciphertext, spec.effectiveBits);
      return { plaintext: stripPadding(plain, 8), algorithm: spec.name };
    }
    if (spec.type === "3des") {
      return { plaintext: stripPadding(tripleDesCbcDecrypt(key, iv, ciphertext), 8), algorithm: spec.name };
    }
    throw new Error(`${spec.name} is not supported for in-browser decryption.`);
  }

  async function decryptPbes2(parameters, passwordBytes, ciphertext) {
    const params = derSequence(parameters.bytes, readDer(parameters.bytes));
    const kdfNode = derSequence(parameters.bytes, params[0]);
    const kdfOid = derOid(kdfNode[0]);
    if (kdfOid !== "1.2.840.113549.1.5.12") {
      throw new Error("Unsupported key derivation function in PKCS #12.");
    }
    const kdfParams = derSequence(parameters.bytes, kdfNode[1]);
    const saltNode = kdfParams[0];
    let salt;
    if (saltNode.tagClass === 0 && saltNode.tag === 4) {
      salt = saltNode.value;
    } else {
      throw new Error("Unsupported PBKDF2 salt encoding.");
    }
    const iterations = derInteger(kdfParams[1]);
    let keyLength = null;
    let prf = "SHA-1";
    let index = 2;
    if (index < kdfParams.length && kdfParams[index].tag === 2) {
      keyLength = derInteger(kdfParams[index]);
      index += 1;
    }
    if (index < kdfParams.length && kdfParams[index].tag === 16) {
      const prfNode = derSequence(parameters.bytes, kdfParams[index]);
      prf = PRF_OIDS[derOid(prfNode[0])] || "SHA-1";
    }
    const schemeNode = derSequence(parameters.bytes, params[1]);
    const cipherOid = derOid(schemeNode[0]);
    const aes = AES_OIDS[cipherOid];
    if (!aes) {
      throw new Error("Unsupported PKCS #12 cipher.");
    }
    const iv = schemeNode[1].value;
    const length = keyLength || aes.length;
    const key = await pbkdf2(encoder.encode(decodePkcs12Password(passwordBytes)), salt, iterations, length, prf);
    const cryptoKey = await crypto.subtle.importKey("raw", key, { name: "AES-CBC" }, false, ["decrypt"]);
    let plaintext;
    try {
      plaintext = new Uint8Array(await crypto.subtle.decrypt({ name: "AES-CBC", iv }, cryptoKey, ciphertext));
    } catch (error) {
      throw new Error("The password could not decrypt this PKCS #12 container. Verify the password and try again.");
    }
    return { plaintext, algorithm: `${aes.name} with PBKDF2-${prf}` };
  }

  async function decryptContentInfo(bytes, node, passwordBytes) {
    const content = derSequence(bytes, node);
    const typeOid = derOid(content[0]);
    if (typeOid === "1.2.840.113549.1.7.1") {
      const wrapper = content[1];
      const inner = derChildrenOf(bytes, wrapper)[0];
      return { plaintext: inner.tag === 4 ? inner.value : inner.value, algorithm: "unencrypted" };
    }
    if (typeOid !== "1.2.840.113549.1.7.6") {
      throw new Error(`Unsupported PKCS #7 content type ${typeOid}.`);
    }
    const encryptedData = derChildrenOf(bytes, content[1])[0];
    const encrypted = derSequence(bytes, encryptedData);
    const info = derSequence(bytes, encrypted[1]);
    const algorithm = derSequence(bytes, info[1]);
    const algorithmOid = derOid(algorithm[0]);
    const ciphertext = info[2].value;
    if (algorithmOid === "1.2.840.113549.1.5.13") {
      return decryptPbes2(algorithm[1], passwordBytes, ciphertext);
    }
    if (PBE_OIDS[algorithmOid]) {
      return decryptPbe(algorithmOid, algorithm[1], passwordBytes, ciphertext);
    }
    throw new Error(`Unsupported PKCS #12 content encryption ${algorithmOid}.`);
  }

  /* ------------------------------------------------------------------ *
   * PKCS #12 container and X.509 certificate metadata
   * ------------------------------------------------------------------ */

  function decodeBmpOrUtf8(bytes) {
    if (bytes.length >= 2 && bytes.length % 2 === 0) {
      let printable = 0;
      let result = "";
      for (let index = 0; index + 1 < bytes.length; index += 2) {
        const code = bytes[index] * 256 + bytes[index + 1];
        if (code === 0) {
          break;
        }
        if (code === 9 || code === 10 || code === 13 || (code >= 32 && code < 0xfffe)) {
          printable += 1;
          result += String.fromCharCode(code);
        }
      }
      if (printable > 0) {
        return result;
      }
    }
    return decoder.decode(bytes);
  }

  async function parsePkcs12(bytes, password) {
    const root = readDer(bytes);
    const top = derSequence(bytes, root);
    const version = derInteger(top[0]);
    if (version !== 3) {
      throw new Error(`Unsupported PKCS #12 version ${version}.`);
    }
    const authSafe = derSequence(bytes, top[1]);
    const authType = derOid(authSafe[0]);
    if (authType !== "1.2.840.113549.1.7.1") {
      throw new Error("Unsupported PKCS #12 authenticated-safe wrapper.");
    }
    const authContent = derChildrenOf(bytes, authSafe[1])[0];
    const safeBytes = authContent.value;

    const passwordBytes = pkcs12Password(password);
    let integrity = "none";
    let macValid = null;
    if (top[2] && top[2].constructed) {
      const macData = derSequence(bytes, top[2]);
      const digestInfo = derSequence(bytes, macData[0]);
      const digestAlgorithm = derSequence(bytes, digestInfo[0]);
      const digestOid = derOid(digestAlgorithm[0]);
      const digestName = DIGEST_OIDS[digestOid];
      if (!digestName) {
        throw new Error("Unsupported PKCS #12 integrity digest.");
      }
      if (!macData[1]) {
        throw new Error("The PKCS #12 integrity block is malformed.");
      }
      const salt = macData[1].value;
      const iterations = macData[2] ? derInteger(macData[2]) : 1;
      const keyLength = digestName === "SHA-1" ? 20 : digestName === "SHA-256" ? 32 : digestName === "SHA-384" ? 48 : 64;
      const key = await pkcs12Kdf(passwordBytes, salt, 3, iterations, keyLength, digestName);
      const expected = await hmac(digestName, key, safeBytes);
      const actual = digestInfo[1] ? digestInfo[1].value : new Uint8Array();
      macValid = expected.length === actual.length && expected.every((byte, index) => byte === actual[index]);
      integrity = digestName;
    }

    return {
      version,
      safeBytes,
      contentInfos: derSequence(safeBytes, readDer(safeBytes)),
      integrity,
      macValid,
      passwordBytes,
    };
  }

  function parseSafe(bytes) {
    const root = readDer(bytes);
    const top = derSequence(bytes, root);
    const contentType = derOid(top[0]);
    if (contentType === "1.2.840.113549.1.7.1") {
      const octet = derChildrenOf(bytes, top[1])[0];
      const inner = octet.value;
      return { contents: derSequence(inner, readDer(inner)), encrypted: false, buffer: inner };
    }
    if (contentType === "1.2.840.113549.1.7.6") {
      throw new Error("ENCRYPTED_SAFE");
    }
    throw new Error(`Unsupported safe content type ${contentType}.`);
  }

  async function collectBags(bytes, contentInfos, passwordBytes) {
    const bags = [];
    for (const contentInfo of contentInfos) {
      const typeOid = derOid(derChildrenOf(bytes, contentInfo)[0]);
      try {
        const parsed = parseSafe(contentInfo.bytes);
        bags.push({ typeOid, encrypted: false, algorithm: "none", contents: parsed.contents, buffer: parsed.buffer });
      } catch (error) {
        if (error.message === "ENCRYPTED_SAFE") {
          const decoded = await decryptContentInfo(bytes, contentInfo, passwordBytes);
          const innerBytes = decoded.plaintext;
          const innerRoot = readDer(innerBytes);
          const inner = derSequence(innerBytes, innerRoot);
          bags.push({ typeOid, encrypted: true, algorithm: decoded.algorithm, contents: inner, buffer: innerBytes });
          continue;
        }
        throw error;
      }
    }
    return bags;
  }

  const BAG_OIDS = {
    key: "1.2.840.113549.1.12.10.1.1",
    pkcs8: "1.2.840.113549.1.12.10.1.2",
    cert: "1.2.840.113549.1.12.10.1.3",
    crl: "1.2.840.113549.1.12.10.1.4",
    secret: "1.2.840.113549.1.12.10.1.5",
    safe: "1.2.840.113549.1.12.10.1.6",
  };

  function decryptPrivateKeyInfo(bytes, node, passwordBytes) {
    const fields = derSequence(bytes, node);
    const algorithm = derSequence(bytes, fields[0]);
    const algorithmOid = derOid(algorithm[0]);
    const ciphertext = fields[1].value;
    if (algorithmOid === "1.2.840.113549.1.5.13") {
      return decryptPbes2(algorithm[1], passwordBytes, ciphertext);
    }
    if (PBE_OIDS[algorithmOid]) {
      return decryptPbe(algorithmOid, algorithm[1], passwordBytes, ciphertext);
    }
    throw new Error(`Unsupported private-key encryption ${algorithmOid}.`);
  }

  async function parseBags(bytes, contents, passwordBytes) {
    const result = { certificates: [], keys: [], algorithms: new Set(), warnings: [] };
    for (const bag of contents) {
      const fields = derSequence(bytes, bag);
      const bagOid = derOid(fields[0]);
      const bagValue = fields[1];
      if (bagOid === BAG_OIDS.cert) {
        const certBag = derChildrenOf(bytes, bagValue)[0];
        const certInfo = derSequence(bytes, certBag);
        const certType = derOid(certInfo[0]);
        if (certType === "1.2.840.113549.1.9.22.1") {
          const certValue = certInfo[1];
          const inner = certValue && certValue.constructed ? derChildrenOf(bytes, certValue)[0] : null;
          const certBytes = inner && inner.tag === 4 ? inner.value : (certValue ? certValue.value : new Uint8Array());
          result.certificates.push(parseCertificate(certBytes));
        } else {
          result.warnings.push(`Certificate bag uses ${certType}.`);
        }
      } else if (bagOid === BAG_OIDS.key || bagOid === BAG_OIDS.pkcs8) {
        const keyInfo = derChildrenOf(bytes, bagValue)[0];
        const keyType = bagOid === BAG_OIDS.pkcs8
          ? derOid(derSequence(bytes, derSequence(bytes, keyInfo)[0])[0])
          : derOid(derSequence(bytes, keyInfo)[0]);
        result.keys.push({ type: keyType, encrypted: bagOid === BAG_OIDS.pkcs8 });
        if (bagOid === BAG_OIDS.pkcs8) {
          const encryptedInfo = derSequence(bytes, keyInfo);
          const algorithm = derSequence(bytes, encryptedInfo[0]);
          const algorithmOid = derOid(algorithm[0]);
          if (algorithmOid === "1.2.840.113549.1.5.13") {
            const pbes2 = derSequence(bytes, derSequence(bytes, algorithm[1])[1]);
            const cipher = AES_OIDS[derOid(pbes2[0])];
            result.algorithms.add(cipher ? cipher.name : "PBES2");
          } else {
            result.algorithms.add(PBE_OIDS[algorithmOid] ? PBE_OIDS[algorithmOid].name : algorithmOid);
          }
          try {
            await decryptPrivateKeyInfo(bytes, keyInfo, passwordBytes);
            result.verified = true;
          } catch (error) {
            result.warnings.push(`Private key check: ${error.message}`);
          }
        }
      }
    }
    return result;
  }

  function parseName(bytes, node) {
    const names = [];
    for (const set of derSequence(bytes, node)) {
      if (!set.constructed) {
        continue;
      }
      for (const attribute of derChildrenOf(bytes, set)) {
        const parts = derSequence(bytes, attribute);
        if (parts.length >= 2) {
          names.push({ oid: derOid(parts[0]), value: derString(parts[1]) });
        }
      }
    }
    return names;
  }

  const NAME_OIDS = {
    "2.5.4.3": "Common Name",
    "2.5.4.6": "Country",
    "2.5.4.7": "Locality",
    "2.5.4.8": "State",
    "2.5.4.10": "Organization",
    "2.5.4.11": "Organizational Unit",
    "1.2.840.113549.1.9.1": "Email",
    "0.9.2342.19200300.100.1.25": "Domain Component",
  };

  function nameValue(names, oid) {
    const entry = names.find((item) => item.oid === oid);
    return entry ? entry.value : "";
  }

  function parseValidity(bytes, node) {
    const values = derSequence(bytes, node);
    return {
      notBefore: values[0] ? derTime(values[0]) : null,
      notAfter: values[1] ? derTime(values[1]) : null,
    };
  }

  function parseExtension(bytes, node) {
    const fields = derSequence(bytes, node);
    const oid = derOid(fields[0]);
    let critical = false;
    let valueNode = fields[1];
    if (valueNode && valueNode.tag === 1) {
      critical = valueNode.value[0] === 0xff;
      valueNode = fields[2];
    }
    const value = { oid, critical, data: valueNode ? valueNode.value : new Uint8Array() };
    if (oid === "2.5.29.19" && valueNode) {
      const inner = derChildrenOf(bytes, valueNode)[0];
      const basic = derSequence(bytes, inner);
      value.basicConstraints = {
        ca: basic[0] ? basic[0].value[0] === 0xff : false,
        pathLength: basic[1] ? derInteger(basic[1]) : null,
      };
    } else if (oid === "2.5.29.15" && valueNode) {
      const bits = derChildrenOf(bytes, valueNode)[0];
      value.keyUsageBits = Array.from(bits.value);
    } else if (oid === "2.5.29.17" && valueNode) {
      const names = derSequence(bytes, derChildrenOf(bytes, valueNode)[0]);
      value.subjectAltNames = names.map((entry) => {
        if (entry.tagClass === 2) {
          const tagNames = { 1: "Email", 2: "DNS", 6: "URI", 7: "IP address" };
          const label = tagNames[entry.tag] || `Tag ${entry.tag}`;
          return `${label}: ${entry.tag === 7 ? Array.from(entry.value).join(".") : derString(entry)}`;
        }
        return `Directory: ${nameValue(parseName(bytes, entry), "2.5.4.3")}`;
      });
    }
    return value;
  }

  function parseCertificate(certBytes) {
    const root = readDer(certBytes);
    const top = derSequence(certBytes, root);
    const tbs = derSequence(certBytes, top[0]);
    let index = 0;
    let version = 1;
    if (tbs[0] && tbs[0].tagClass === 2 && tbs[0].tag === 0) {
      version = derInteger(derChildrenOf(certBytes, tbs[0])[0]) + 1;
      index = 1;
    }
    const serial = derInteger(tbs[index]);
    index += 1;
    const signatureAlgorithm = derOid(derSequence(certBytes, tbs[index])[0]);
    index += 1;
    const issuer = parseName(certBytes, tbs[index]);
    index += 1;
    const validity = parseValidity(certBytes, tbs[index]);
    index += 1;
    const subject = parseName(certBytes, tbs[index]);
    index += 1;
    const spki = tbs[index];
    const spkiParts = derSequence(certBytes, spki);
    const keyAlgorithm = derOid(derSequence(certBytes, spkiParts[0])[0]);
    const extensions = [];
    for (let cursor = index; cursor < tbs.length; cursor += 1) {
      if (tbs[cursor].tagClass === 2 && tbs[cursor].tag === 3) {
        const extensionList = derChildrenOf(certBytes, tbs[cursor])[0];
        for (const extension of derSequence(certBytes, extensionList)) {
          extensions.push(parseExtension(certBytes, extension));
        }
      }
    }
    const now = Date.now();
    const notBefore = validity.notBefore ? validity.notBefore.getTime() : null;
    const notAfter = validity.notAfter ? validity.notAfter.getTime() : null;
    let status = "valid";
    if (notBefore && now < notBefore) {
      status = "not yet valid";
    } else if (notAfter && now > notAfter) {
      status = "expired";
    }
    return {
      version,
      serial: serial.toString(16).toUpperCase().padStart(2, "0"),
      signatureAlgorithm,
      issuer,
      subject,
      validity,
      keyAlgorithm,
      extensions,
      status,
      commonName: nameValue(subject, "2.5.4.3"),
      organization: nameValue(subject, "2.5.4.10"),
      organizationalUnit: nameValue(subject, "2.5.4.11"),
      country: nameValue(subject, "2.5.4.6"),
      issuerCommonName: nameValue(issuer, "2.5.4.3"),
    };
  }

  function describeKeyAlgorithm(oid) {
    const names = {
      "1.2.840.113549.1.1.1": "RSA",
      "1.2.840.10045.2.1": "ECDSA",
      "1.2.840.10040.4.1": "DSA",
      "1.3.101.112": "Ed25519",
      "1.3.101.113": "Ed448",
    };
    return names[oid] || oid;
  }

  function daysUntil(date) {
    if (!date) {
      return null;
    }
    return Math.ceil((date.getTime() - Date.now()) / 86400000);
  }

  /* ------------------------------------------------------------------ *
   * Provisioning profile
   * ------------------------------------------------------------------ */

  function parseProvisioningProfile(bytes) {
    const textContent = decoder.decode(bytes);
    const startMarker = "<?xml";
    const endMarker = "</plist>";
    const start = textContent.indexOf(startMarker);
    const end = textContent.indexOf(endMarker);
    if (start === -1 || end === -1) {
      throw new Error("The provisioning profile does not contain a readable plist payload.");
    }
    const xml = textContent.slice(start, end + endMarker.length);
    const documentNode = new DOMParser().parseFromString(xml, "application/xml");
    const parserError = documentNode.querySelector("parsererror");
    if (parserError) {
      throw new Error("The provisioning profile plist is malformed.");
    }
    const plist = documentNode.querySelector("plist");
    const dictionary = plist ? Array.from(plist.children).find((node) => node.tagName === "dict") : null;
    if (!dictionary) {
      throw new Error("The provisioning profile has no root dictionary.");
    }
    const values = parsePlistDict(dictionary);
    const entitlements = values.Entitlements || {};
    const devices = Array.isArray(values.ProvisionedDevices) ? values.ProvisionedDevices : [];
    const certificates = Array.isArray(values.DeveloperCertificates) ? values.DeveloperCertificates : [];
    const expiration = values.ExpirationDate ? new Date(values.ExpirationDate) : null;
    return {
      name: text(values.Name),
      uuid: text(values.UUID),
      teamName: text(values.TeamName),
      teamIdentifier: Array.isArray(values.TeamIdentifier) ? values.TeamIdentifier.join(", ") : text(values.TeamIdentifier),
      appIdName: text(values.AppIDName),
      applicationIdentifier: text(entitlements["application-identifier"] || entitlements["com.apple.application-identifier"]),
      bundleIdentifier: (text(entitlements["application-identifier"] || "").split(".").slice(1).join(".")) || DEFAULT_BUNDLE_ID,
      devices,
      certificates: certificates.map((value) => {
        try {
          return parseCertificate(new Uint8Array(value));
        } catch (error) {
          return null;
        }
      }).filter(Boolean),
      expiration: expiration && !Number.isNaN(expiration.getTime()) ? expiration : null,
      creation: values.CreationDate ? new Date(values.CreationDate) : null,
      provisionsAllDevices: Boolean(values.ProvisionsAllDevices),
      platform: Array.isArray(values.Platform) ? values.Platform.join(", ") : "iOS",
      getTaskAllow: Boolean(entitlements.get_task_allow),
      betaReports: Boolean(entitlements["beta-reports-active"]),
      entitlements,
    };
  }

  function parsePlistDict(dict) {
    const result = {};
    const children = Array.from(dict.children);
    for (let index = 0; index + 1 < children.length; index += 2) {
      const keyNode = children[index];
      const valueNode = children[index + 1];
      if (keyNode.tagName !== "key") {
        continue;
      }
      result[keyNode.textContent] = parsePlistValue(valueNode);
    }
    return result;
  }

  function parsePlistValue(node) {
    switch (node.tagName) {
      case "dict":
        return parsePlistDict(node);
      case "array":
        return Array.from(node.children).map(parsePlistValue);
      case "string":
        return node.textContent || "";
      case "integer":
        return Number(node.textContent || 0);
      case "real":
        return Number(node.textContent || 0);
      case "true":
        return true;
      case "false":
        return false;
      case "date":
        return node.textContent || "";
      case "data": {
        const value = (node.textContent || "").trim();
        return value ? base64ToBytes(value) : new Uint8Array();
      }
      default:
        return node.textContent || "";
    }
  }

  function profileMatchesBundle(profile, bundleIdentifier) {
    if (!profile.applicationIdentifier) {
      return { match: false, reason: "No application identifier is declared." };
    }
    const pattern = profile.applicationIdentifier.replace(/^[^.]+\./, "");
    if (pattern === bundleIdentifier) {
      return { match: true, reason: "exact" };
    }
    if (pattern === "*") {
      return { match: true, reason: "wildcard" };
    }
    if (pattern.endsWith(".*") && bundleIdentifier.startsWith(pattern.slice(0, -1))) {
      return { match: true, reason: "wildcard" };
    }
    return { match: false, reason: `Profile covers ${pattern}.` };
  }

  function deviceIsProvisioned(profile, udid) {
    if (profile.provisionsAllDevices) {
      return true;
    }
    if (!profile.devices.length) {
      return false;
    }
    if (!udid) {
      return null;
    }
    return profile.devices.some((device) => device.toLowerCase() === udid.toLowerCase());
  }

  /* ------------------------------------------------------------------ *
   * ZIP package reader (central directory, no extraction to a server)
   * ------------------------------------------------------------------ */

  function findEndOfCentralDirectory(bytes) {
    const minimum = Math.max(0, bytes.length - 22 - 0xffff);
    for (let offset = bytes.length - 22; offset >= minimum; offset -= 1) {
      if (bytes[offset] === 0x50 && bytes[offset + 1] === 0x4b && bytes[offset + 2] === 0x05 && bytes[offset + 3] === 0x06) {
        return offset;
      }
    }
    throw new Error("The package is not a readable ZIP archive.");
  }

  function readZipEntries(bytes) {
    const eocd = findEndOfCentralDirectory(bytes);
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const count = view.getUint16(eocd + 10, true);
    const centralOffset = view.getUint32(eocd + 16, true);
    const entries = [];
    let offset = centralOffset;
    for (let index = 0; index < count; index += 1) {
      if (view.getUint32(offset, true) !== 0x02014b50) {
        throw new Error("The ZIP central directory is damaged.");
      }
      const compression = view.getUint16(offset + 10, true);
      const compressedSize = view.getUint32(offset + 20, true);
      const uncompressedSize = view.getUint32(offset + 24, true);
      const nameLength = view.getUint16(offset + 28, true);
      const extraLength = view.getUint16(offset + 30, true);
      const commentLength = view.getUint16(offset + 32, true);
      const localOffset = view.getUint32(offset + 42, true);
      const nameBytes = bytes.subarray(offset + 46, offset + 46 + nameLength);
      const name = decoder.decode(nameBytes);
      entries.push({ name, compression, compressedSize, uncompressedSize, localOffset });
      offset += 46 + nameLength + extraLength + commentLength;
    }
    return { entries, view };
  }

  async function readZipEntry(bytes, info, entry) {
    const view = info.view;
    const offset = entry.localOffset;
    if (view.getUint32(offset, true) !== 0x04034b50) {
      throw new Error(`The local header for ${entry.name} is damaged.`);
    }
    const nameLength = view.getUint16(offset + 26, true);
    const extraLength = view.getUint16(offset + 28, true);
    const start = offset + 30 + nameLength + extraLength;
    const data = bytes.subarray(start, start + entry.compressedSize);
    if (entry.compression === 0) {
      return data;
    }
    if (entry.compression === 8) {
      if (typeof DecompressionStream === "undefined") {
        throw new Error("This browser cannot inflate compressed package entries.");
      }
      const stream = new Blob([data]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
      const buffer = await new Response(stream).arrayBuffer();
      return new Uint8Array(buffer);
    }
    throw new Error(`Unsupported ZIP compression method ${entry.compression}.`);
  }

  async function inspectIpa(bytes) {
    const info = readZipEntries(bytes);
    const appPrefix = info.entries
      .map((entry) => entry.name)
      .find((name) => /^Payload\/[^/]+\.app\/$/.test(name) || /^Payload\/[^/]+\.app\/Info\.plist$/.test(name));
    if (!appPrefix) {
      throw new Error("The package does not contain a Payload application bundle.");
    }
    const appRoot = appPrefix.replace(/Info\.plist$/, "");
    const infoEntry = info.entries.find((entry) => entry.name === `${appRoot}Info.plist`);
    if (!infoEntry) {
      throw new Error("The application bundle has no Info.plist.");
    }
    const plistBytes = await readZipEntry(bytes, info, infoEntry);
    const plist = parseInfoPlist(plistBytes);
    const profileEntry = info.entries.find((entry) => entry.name === `${appRoot}embedded.mobileprovision`);
    const profile = profileEntry ? parseProvisioningProfile(await readZipEntry(bytes, info, profileEntry)) : null;
    return {
      entries: info.entries.length,
      appRoot,
      bundleIdentifier: text(plist.CFBundleIdentifier),
      version: text(plist.CFBundleShortVersionString),
      build: text(plist.CFBundleVersion),
      displayName: text(plist.CFBundleDisplayName || plist.CFBundleName),
      executable: text(plist.CFBundleExecutable),
      minimumOs: text(plist.MinimumOSVersion),
      profile,
      plist,
    };
  }

  function parseInfoPlist(bytes) {
    let xml = decoder.decode(bytes);
    if (xml.indexOf("<?xml") === -1) {
      const start = xml.indexOf("<plist");
      const end = xml.lastIndexOf("</plist>");
      if (start === -1 || end === -1) {
        throw new Error("Info.plist is a binary plist; only XML property lists can be inspected here.");
      }
      xml = xml.slice(start, end + "</plist>".length);
    }
    const documentNode = new DOMParser().parseFromString(xml, "application/xml");
    if (documentNode.querySelector("parsererror")) {
      throw new Error("Info.plist is malformed.");
    }
    const dict = documentNode.querySelector("plist > dict");
    if (!dict) {
      throw new Error("Info.plist has no root dictionary.");
    }
    return parsePlistDict(dict);
  }

  /* ------------------------------------------------------------------ *
   * Manifest construction
   * ------------------------------------------------------------------ */

  function buildManifest({ ipaUrl, bundleIdentifier, version, title, subtitle = "", displayImage = "", fullSizeImage = "" }) {
    const assets = [`\t\t\t<dict>\n\t\t\t\t<key>kind</key>\n\t\t\t\t${plistString("software-package")}\n\t\t\t\t<key>url</key>\n\t\t\t\t${plistString(ipaUrl)}\n\t\t\t</dict>`];
    if (displayImage) {
      assets.push(`\t\t\t<dict>\n\t\t\t\t<key>kind</key>\n\t\t\t\t${plistString("display-image")}\n\t\t\t\t<key>needs-shine</key>\n\t\t\t\t<false/>\n\t\t\t\t<key>url</key>\n\t\t\t\t${plistString(displayImage)}\n\t\t\t</dict>`);
    }
    if (fullSizeImage) {
      assets.push(`\t\t\t<dict>\n\t\t\t\t<key>kind</key>\n\t\t\t\t${plistString("full-size-image")}\n\t\t\t\t<key>needs-shine</key>\n\t\t\t\t<false/>\n\t\t\t\t<key>url</key>\n\t\t\t\t${plistString(fullSizeImage)}\n\t\t\t</dict>`);
    }
    const metadata = [
      plistKey("bundle-identifier"), plistString(bundleIdentifier),
      plistKey("bundle-version"), plistString(version),
      plistKey("kind"), plistString("software"),
      plistKey("title"), plistString(title),
    ];
    if (subtitle) {
      metadata.push(plistKey("subtitle"), plistString(subtitle));
    }
    return `<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n${plistKey("items")}\n\t<array>\n\t\t<dict>\n\t\t\t<key>assets</key>\n\t\t\t<array>\n${assets.join("\n")}\n\t\t\t</array>\n\t\t\t<key>metadata</key>\n\t\t\t<dict>\n${metadata.map((line) => `\t\t\t\t${line}`).join("\n")}\n\t\t\t</dict>\n\t\t</dict>\n\t</array>\n</dict>\n</plist>\n`;
  }

  function buildOtaUrl(manifestUrl) {
    return `itms-services://?action=download-manifest&url=${encodeURIComponent(manifestUrl)}`;
  }

  function renderFacts(container, facts) {
    container.innerHTML = facts
      .filter((fact) => fact.value !== undefined && fact.value !== null && fact.value !== "")
      .map((fact) => `<div class="fact"><dt>${escapeHtml(fact.label)}</dt><dd>${escapeHtml(fact.value)}</dd></div>`)
      .join("");
    container.hidden = false;
  }

  function initSigner() {
    const run = $("signer-run");
    const download = $("download-manifest");
    const copyLink = $("copy-manifest-link");
    const installLink = $("ota-install");
    let manifestText = "";
    let manifestUrl = "";

    async function sign() {
      const p12File = $("p12-file").files[0];
      const provisionFile = $("provision-file").files[0];
      const ipaFile = $("ipa-file").files[0];
      const password = $("p12-password").value;
      const ipaUrl = $("ipa-url").value.trim();
      const requestedManifestUrl = $("manifest-url").value.trim();
      const bundleIdentifier = $("bundle-id").value.trim();
      const version = $("bundle-version").value.trim();
      const warnings = [];

      $("signer-output-wrap").hidden = true;
      $("manifest-output-wrap").hidden = true;
      $("signer-facts").hidden = true;
      download.disabled = true;
      copyLink.disabled = true;
      installLink.hidden = true;
      installLink.setAttribute("href", "#");
      manifestText = "";
      manifestUrl = "";

      if (!p12File || !provisionFile || !ipaFile) {
        setStatus($("signer-status"), "Select the .p12 identity, provisioning profile, and .ipa package.", "error");
        return;
      }
      if (!isValidHttpsUrl(ipaUrl)) {
        setStatus($("signer-status"), "Enter the HTTPS URL where this package will be hosted.", "error");
        return;
      }
      if (!isBundleIdentifier(bundleIdentifier)) {
        setStatus($("signer-status"), "Enter a valid bundle identifier.", "error");
        return;
      }
      if (!isVersion(version)) {
        setStatus($("signer-status"), "Enter a valid version, such as 1.0 or 1.0.0.", "error");
        return;
      }
      if (requestedManifestUrl && !isValidHttpsUrl(requestedManifestUrl)) {
        setStatus($("signer-status"), "The manifest URL must use HTTPS.", "error");
        return;
      }

      run.disabled = true;
      setStatus($("signer-status"), "Reading local files…");
      try {
        const [p12Bytes, profileBytes, ipaBytes] = await Promise.all([
          readFile(p12File),
          readFile(provisionFile),
          readFile(ipaFile),
        ]);

        setStatus($("signer-status"), "Verifying the PKCS #12 identity and password…");
        const identity = await parsePkcs12(p12Bytes, password);
        if (identity.macValid === false) {
          throw new Error("The identity password is incorrect, or the .p12 file is damaged.");
        }
        const bagGroups = await collectBags(identity.safeBytes, identity.contentInfos, identity.passwordBytes);
        const bags = { certificates: [], keys: [], algorithms: new Set(), warnings: [], macValid: identity.macValid };
        for (const group of bagGroups) {
          const decoded = await parseBags(group.buffer, group.contents, identity.passwordBytes);
          bags.certificates.push(...decoded.certificates);
          bags.keys.push(...decoded.keys);
          decoded.algorithms.forEach((algorithm) => bags.algorithms.add(algorithm));
          bags.warnings.push(...decoded.warnings);
        }
        if (!bags.certificates.length) {
          throw new Error("No certificate was found in the identity. Check that the .p12 contains a signing certificate.");
        }
        if (!bags.keys.length) {
          throw new Error("No private key was found in the identity.");
        }

        setStatus($("signer-status"), "Reading the provisioning profile…");
        const profile = parseProvisioningProfile(profileBytes);
        const match = profileMatchesBundle(profile, bundleIdentifier);
        if (!match.match) {
          warnings.push(`The profile does not cover ${bundleIdentifier}: ${match.reason}`);
        }
        if (profile.expiration && profile.expiration.getTime() < Date.now()) {
          warnings.push("The provisioning profile is expired.");
        }
        const remainingDays = daysUntil(profile.expiration);
        if (remainingDays !== null && remainingDays <= 14 && remainingDays >= 0) {
          warnings.push(`The provisioning profile expires in ${remainingDays} day${remainingDays === 1 ? "" : "s"}.`);
        }

        setStatus($("signer-status"), "Inspecting the application package…");
        const packageInfo = await inspectIpa(ipaBytes);
        if (packageInfo.bundleIdentifier && packageInfo.bundleIdentifier !== bundleIdentifier) {
          warnings.push(`The package declares ${packageInfo.bundleIdentifier}; the manifest will use ${bundleIdentifier}.`);
        }
        if (packageInfo.version && packageInfo.version !== version) {
          warnings.push(`The package declares version ${packageInfo.version}; the manifest will use ${version}.`);
        }
        if (packageInfo.profile) {
          const embeddedMatch = profileMatchesBundle(packageInfo.profile, bundleIdentifier);
          if (!embeddedMatch.match) {
            warnings.push(`The embedded profile does not cover ${bundleIdentifier}: ${embeddedMatch.reason}`);
          }
        }
        const packageDigest = bytesToHex(await digest("SHA-256", ipaBytes));

        const certificate = bags.certificates[0];
        const keyDescription = bags.keys.length
          ? `${bags.keys.length} private key${bags.keys.length === 1 ? "" : "s"} (${Array.from(bags.algorithms).join(", ") || "PKCS #8"})`
          : "key bag detected";

        setStatus($("signer-status"), "Building the over-the-air manifest…");
        manifestText = buildManifest({
          ipaUrl,
          bundleIdentifier,
          version,
          title: packageInfo.displayName || APP_NAME,
          subtitle: `${packageInfo.displayName || APP_NAME} ${version}`,
        });
        manifestUrl = requestedManifestUrl;

        renderFacts($("signer-facts"), [
          { label: "Certificate", value: certificate.commonName },
          { label: "Organization", value: certificate.organization },
          { label: "Team / Unit", value: certificate.organizationalUnit },
          { label: "Certificate status", value: certificate.status },
          { label: "Certificate expires", value: certificate.validity.notAfter ? certificate.validity.notAfter.toISOString().slice(0, 10) : "" },
          { label: "Issuer", value: certificate.issuerCommonName },
          { label: "Key algorithm", value: describeKeyAlgorithm(certificate.keyAlgorithm) },
          { label: "Key material", value: keyDescription },
          { label: "Profile", value: profile.name },
          { label: "Profile UUID", value: profile.uuid },
          { label: "Team", value: `${profile.teamName} (${profile.teamIdentifier})` },
          { label: "Profile coverage", value: match.reason },
          { label: "Provisioned devices", value: profile.provisionsAllDevices ? "All devices" : String(profile.devices.length) },
          { label: "Package", value: packageInfo.displayName },
          { label: "Package identifier", value: packageInfo.bundleIdentifier },
          { label: "Package version", value: `${packageInfo.version} (${packageInfo.build})` },
          { label: "Minimum OS", value: packageInfo.minimumOs },
          { label: "Archive entries", value: String(packageInfo.entries) },
          { label: "Package SHA-256", value: packageDigest },
        ]);
        $("signer-output").textContent = [
          "Local verification report",
          "=========================",
          "Certificate chain: " + bags.certificates.map((entry) => entry.commonName).join(" → "),
          "Private key bags: " + bags.keys.length,
          "Key protection: " + (Array.from(bags.algorithms).join(", ") || "PKCS #12 shrouded key bag"),
          "Profile UUID: " + (profile.uuid || "not declared"),
          "Profile devices: " + (profile.provisionsAllDevices ? "all devices" : profile.devices.join(", ") || "none"),
          "Package: " + (packageInfo.appRoot || "not declared"),
          "Bundle: " + (packageInfo.bundleIdentifier || "not declared"),
          "Version: " + (packageInfo.version || "not declared") + " (" + (packageInfo.build || "?") + ")",
          "SHA-256: " + packageDigest,
          "Warnings: " + (warnings.length ? warnings.join(" | ") : "none"),
        ].join("\n");
        $("signer-output-wrap").hidden = false;
        $("manifest-output").textContent = manifestText;
        $("manifest-output-wrap").hidden = false;

        const statusKind = warnings.length ? "warning" : "success";
        const statusMessage = warnings.length
          ? `Manifest built with ${warnings.length} warning${warnings.length === 1 ? "" : "s"}: ${warnings.join(" ")}`
          : "Identity, profile, and package verified locally. The manifest is ready.";
        setStatus($("signer-status"), statusMessage, statusKind);
        download.disabled = false;
        refreshInstallLink();
      } catch (error) {
        setStatus($("signer-status"), error.message || "Local verification failed.", "error");
        $("signer-facts").hidden = true;
      } finally {
        run.disabled = false;
      }
    }

    run.addEventListener("click", sign);
    download.addEventListener("click", () => {
      if (!manifestText) {
        return;
      }
      downloadBlob("manifest.plist", manifestText, "application/x-plist");
    });
    copyLink.addEventListener("click", () => {
      if (!manifestUrl) {
        return;
      }
      copyText(buildOtaUrl(manifestUrl), copyLink);
    });
    installLink.addEventListener("click", (event) => {
      if (!manifestUrl) {
        event.preventDefault();
      }
    });

    function refreshInstallLink() {
      const value = $("manifest-url").value.trim();
      const ready = Boolean(manifestText) && isValidHttpsUrl(value);
      manifestUrl = ready ? value : "";
      if (ready) {
        installLink.href = buildOtaUrl(value);
        installLink.hidden = false;
        copyLink.disabled = false;
      } else {
        installLink.hidden = true;
        installLink.setAttribute("href", "#");
        copyLink.disabled = true;
      }
    }
    $("manifest-url").addEventListener("input", refreshInstallLink);
    $("signer-run").addEventListener("click", refreshInstallLink);
  }

  /* ------------------------------------------------------------------ *
   * Device enrollment profile
   * ------------------------------------------------------------------ */

  function buildEnrollmentProfile({ endpoint, organization = APP_NAME, displayName = "IyanZign Device Inspector" }) {
    const uuid = randomUuid();
    const challenge = randomUuid().replace(/-/g, "");
    const payloadUuid = randomUuid();
    return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>PayloadContent</key>
	<dict>
		<key>URL</key>
		${plistString(endpoint)}
		<key>DeviceAttributes</key>
		<array>
			<string>UDID</string>
			<string>PRODUCT</string>
			<string>VERSION</string>
			<string>SERIAL</string>
			<string>IMEI</string>
			<string>ICCID</string>
		</array>
		<key>Challenge</key>
		${plistString(challenge)}
	</dict>
	<key>PayloadDescription</key>
	${plistString("Requests the device identifier, product model, and operating system version. The values are delivered only to the enrollment endpoint you configured.")}
	<key>PayloadDisplayName</key>
	${plistString(displayName)}
	<key>PayloadIdentifier</key>
	${plistString(`com.iyanzign.profile.${payloadUuid}`)}
	<key>PayloadOrganization</key>
	${plistString(organization)}
	<key>PayloadType</key>
	<string>Profile Service</string>
	<key>PayloadUUID</key>
	${plistString(uuid)}
	<key>PayloadVersion</key>
	<integer>1</integer>
</dict>
</plist>
`;
  }

  function browserDeviceInfo() {
    const userAgent = navigator.userAgent;
    const platform = navigator.platform || "unknown";
    const isIPad = /iPad/.test(userAgent) || (platform === "MacIntel" && navigator.maxTouchPoints > 1);
    const isIPhone = /iPhone/.test(userAgent);
    const product = isIPad ? "iPad" : isIPhone ? "iPhone" : /Mac/.test(platform) ? "Mac" : platform;
    const match = userAgent.match(/(?:CPU OS|CPU iPhone OS|OS) (\d+[_\d]*)/);
    const version = match ? match[1].replace(/_/g, ".") : "Unavailable";
    const standaloneQuery = typeof window.matchMedia === "function"
      ? window.matchMedia("(display-mode: standalone)")
      : null;
    const standalone = window.navigator.standalone === true || (standaloneQuery ? standaloneQuery.matches : false);
    const width = window.screen.width;
    const height = window.screen.height;
    const scale = window.devicePixelRatio || 1;
    return {
      product,
      platform,
      version,
      standalone: standalone ? "Home Screen web app" : "Safari tab",
      screen: `${width} × ${height} points`,
      pixelRatio: `${scale}×`,
      touchPoints: String(navigator.maxTouchPoints || 0),
      language: navigator.language || "unknown",
      cookies: navigator.cookieEnabled ? "Enabled" : "Disabled",
      onLine: navigator.onLine ? "Online" : "Offline",
      memory: navigator.deviceMemory ? `${navigator.deviceMemory} GB (approximate)` : "Not exposed",
      cores: navigator.hardwareConcurrency ? String(navigator.hardwareConcurrency) : "Not exposed",
      userAgent,
      reportedAt: new Date().toISOString(),
    };
  }

  function renderDeviceInfo() {
    const info = browserDeviceInfo();
    const facts = [
      { label: "Product class", value: info.product },
      { label: "OS version", value: info.version },
      { label: "Display mode", value: info.standalone },
      { label: "Screen", value: info.screen },
      { label: "Pixel ratio", value: info.pixelRatio },
      { label: "Touch points", value: info.touchPoints },
      { label: "Language", value: info.language },
      { label: "Logical cores", value: info.cores },
      { label: "Memory", value: info.memory },
      { label: "Network", value: info.onLine },
    ];
    renderFacts($("device-facts"), facts);
    $("device-report").textContent = [
      "IyanZign Safari device report",
      "==============================",
      `Product class: ${info.product}`,
      `Platform: ${info.platform}`,
      `OS version: ${info.version}`,
      `Display mode: ${info.standalone}`,
      `Screen: ${info.screen}`,
      `Pixel ratio: ${info.pixelRatio}`,
      `Touch points: ${info.touchPoints}`,
      `Language: ${info.language}`,
      `Logical cores: ${info.cores}`,
      `Memory: ${info.memory}`,
      `Cookies: ${info.cookies}`,
      `Network: ${info.onLine}`,
      `Reported at: ${info.reportedAt}`,
      `User agent: ${info.userAgent}`,
      "",
      "UDID, serial number, IMEI, and ICCID are intentionally not exposed to",
      "web pages. Generate the enrollment profile above to retrieve them from",
      "the device through your own HTTPS endpoint.",
    ].join("\n");
    $("device-report").dataset.payload = JSON.stringify(info, null, 2);
  }

  function initDeviceInspector() {
    renderDeviceInfo();
    $("create-profile").addEventListener("click", () => {
      const endpoint = $("collector-url").value.trim();
      if (!isValidHttpsUrl(endpoint)) {
        setStatus($("profile-status"), "Enter the HTTPS endpoint that will receive the device attributes.", "error");
        return;
      }
      const profile = buildEnrollmentProfile({ endpoint });
      downloadBlob("IyanZign-device-inspector.mobileconfig", profile, "application/x-apple-aspen-config");
      setStatus($("profile-status"), "Profile downloaded. Open it from Safari Downloads, then install it under Settings › Profile Downloaded. It reports attributes only to the endpoint you configured.", "success");
    });
    $("copy-device-report").addEventListener("click", async () => {
      const info = browserDeviceInfo();
      const report = JSON.stringify(info, null, 2);
      const copied = await copyText(report, $("copy-device-report"));
      setStatus($("profile-status"), copied ? "Device report copied." : "Unable to access the clipboard.", copied ? "success" : "error");
    });
    window.addEventListener("online", renderDeviceInfo);
    window.addEventListener("offline", renderDeviceInfo);
  }

  /* ------------------------------------------------------------------ *
   * Repository feed builder and decoder
   * ------------------------------------------------------------------ */

  function newFeed() {
    return {
      name: "IyanZign",
      identifier: "com.iyanzign.apps",
      subtitle: "Precision-crafted releases",
      description: "Signed IyanZign packages for iPhone, iPad, and Mac.",
      iconURL: "",
      website: "",
      tintColor: "38BDF8",
      apps: [],
    };
  }

  const feedState = { feed: newFeed(), selectedApp: -1, selectedVersion: -1 };

  function cleanObject(value) {
    if (Array.isArray(value)) {
      return value.map(cleanObject).filter((entry) => !(entry === "" || entry === null || entry === undefined));
    }
    if (value && typeof value === "object") {
      const result = {};
      for (const [key, child] of Object.entries(value)) {
        const cleaned = cleanObject(child);
        if (cleaned === "" || cleaned === null || cleaned === undefined) {
          continue;
        }
        if (Array.isArray(cleaned) && cleaned.length === 0) {
          continue;
        }
        if (cleaned && typeof cleaned === "object" && !Array.isArray(cleaned) && Object.keys(cleaned).length === 0) {
          continue;
        }
        result[key] = cleaned;
      }
      return result;
    }
    return value;
  }

  function currentAppForm() {
    return {
      name: $("app-name").value.trim(),
      bundleIdentifier: $("app-bundle").value.trim(),
      developerName: $("app-developer").value.trim(),
      subtitle: $("app-subtitle").value.trim(),
      localizedDescription: $("app-description").value.trim(),
      iconURL: $("app-icon").value.trim(),
      category: $("app-category").value.trim(),
      versions: [],
    };
  }

  function currentVersionForm() {
    return {
      version: $("version-number").value.trim(),
      date: $("version-date").value,
      size: Number($("version-size").value || 0),
      downloadURL: $("version-url").value.trim(),
      minOSVersion: $("version-min-os").value.trim(),
      sha256: $("version-sha").value.trim().toLowerCase(),
      localizedDescription: $("version-notes").value.trim(),
    };
  }

  function fillAppForm(app) {
    $("app-name").value = app.name || "";
    $("app-bundle").value = app.bundleIdentifier || "";
    $("app-developer").value = app.developerName || "";
    $("app-subtitle").value = app.subtitle || "";
    $("app-description").value = app.localizedDescription || "";
    $("app-icon").value = app.iconURL || "";
    $("app-category").value = app.category || "";
  }

  function clearAppForm() {
    feedState.selectedApp = -1;
    feedState.selectedVersion = -1;
    ["app-name", "app-bundle", "app-developer", "app-subtitle", "app-description", "app-icon", "app-category"].forEach((id) => {
      $(id).value = "";
    });
    $("remove-app").disabled = true;
    renderApps();
    renderVersions();
  }

  function sortVersions(versions) {
    return versions.sort((left, right) => {
      const a = String(left.version || "").split(".").map((part) => Number(part) || 0);
      const b = String(right.version || "").split(".").map((part) => Number(part) || 0);
      for (let index = 0; index < Math.max(a.length, b.length); index += 1) {
        const difference = (b[index] || 0) - (a[index] || 0);
        if (difference) {
          return difference;
        }
      }
      return String(right.date || "").localeCompare(String(left.date || ""));
    });
  }

  function saveApp() {
    const app = currentAppForm();
    if (!app.name || !app.bundleIdentifier) {
      setStatus($("profile-status"), "", "");
      showValidation([{ level: "fail", message: "Package name and bundle identifier are required." }]);
      return;
    }
    if (!isBundleIdentifier(app.bundleIdentifier)) {
      showValidation([{ level: "fail", message: `Invalid bundle identifier: ${app.bundleIdentifier}` }]);
      return;
    }
    if (feedState.selectedApp >= 0 && feedState.feed.apps[feedState.selectedApp]) {
      app.versions = feedState.feed.apps[feedState.selectedApp].versions || [];
      feedState.feed.apps[feedState.selectedApp] = app;
    } else {
      feedState.feed.apps.push(app);
      feedState.selectedApp = feedState.feed.apps.length - 1;
    }
    feedState.selectedVersion = -1;
    renderApps();
    renderVersions();
    renderFeed();
  }

  function removeSelectedApp() {
    if (feedState.selectedApp < 0) {
      return;
    }
    feedState.feed.apps.splice(feedState.selectedApp, 1);
    clearAppForm();
    renderFeed();
  }

  function addVersion() {
    if (feedState.selectedApp < 0) {
      showValidation([{ level: "fail", message: "Select a package before adding versions." }]);
      return;
    }
    const version = currentVersionForm();
    if (!version.version) {
      showValidation([{ level: "fail", message: "A version number is required." }]);
      return;
    }
    if (!isVersion(version.version)) {
      showValidation([{ level: "fail", message: `Invalid version number: ${version.version}` }]);
      return;
    }
    if (version.downloadURL && !isValidHttpsUrl(version.downloadURL)) {
      showValidation([{ level: "fail", message: "The download URL must use HTTPS." }]);
      return;
    }
    const versions = feedState.feed.apps[feedState.selectedApp].versions || [];
    const existingIndex = versions.findIndex((entry) => entry.version === version.version);
    if (existingIndex >= 0) {
      versions[existingIndex] = version;
    } else {
      versions.push(version);
    }
    feedState.feed.apps[feedState.selectedApp].versions = sortVersions(versions);
    feedState.selectedVersion = feedState.feed.apps[feedState.selectedApp].versions.indexOf(version);
    renderVersions();
    renderFeed();
  }

  function removeVersion(index) {
    if (feedState.selectedApp < 0) {
      return;
    }
    feedState.feed.apps[feedState.selectedApp].versions.splice(index, 1);
    renderVersions();
    renderFeed();
  }

  function renderApps() {
    const list = $("apps-list");
    if (!feedState.feed.apps.length) {
      list.innerHTML = '<div class="app-row"><div class="grow"><div class="title">No packages yet</div><div class="subtitle">Add a package using the form below.</div></div></div>';
      return;
    }
    list.innerHTML = "";
    feedState.feed.apps.forEach((app, index) => {
      const row = document.createElement("div");
      row.className = "app-row";
      row.innerHTML = `<div class="grow"><div class="title">${escapeHtml(app.name)}</div><div class="subtitle">${escapeHtml(app.bundleIdentifier)} · ${app.versions ? app.versions.length : 0} version${app.versions && app.versions.length === 1 ? "" : "s"}</div></div>`;
      const edit = document.createElement("button");
      edit.type = "button";
      edit.className = "icon-button";
      edit.textContent = feedState.selectedApp === index ? "Selected" : "Edit";
      edit.addEventListener("click", () => {
        feedState.selectedApp = index;
        feedState.selectedVersion = -1;
        fillAppForm(app);
        $("remove-app").disabled = false;
        renderApps();
        renderVersions();
      });
      row.appendChild(edit);
      list.appendChild(row);
    });
  }

  function renderVersions() {
    const list = $("versions-list");
    const app = feedState.feed.apps[feedState.selectedApp];
    if (!app || !app.versions || !app.versions.length) {
      list.innerHTML = '<div class="version-row"><div class="grow"><div class="title">No versions</div><div class="subtitle">Select a package and add its first release.</div></div></div>';
      return;
    }
    list.innerHTML = "";
    app.versions.forEach((version, index) => {
      const row = document.createElement("div");
      row.className = "version-row";
      row.innerHTML = `<div class="grow"><div class="title">${escapeHtml(version.version)}</div><div class="subtitle">${escapeHtml(version.downloadURL || "No download URL")} · ${formatBytes(version.size)}</div></div>`;
      const edit = document.createElement("button");
      edit.type = "button";
      edit.className = "icon-button";
      edit.textContent = "Edit";
      edit.addEventListener("click", () => {
        feedState.selectedVersion = index;
        $("version-number").value = version.version || "";
        $("version-date").value = version.date || "";
        $("version-size").value = version.size || "";
        $("version-url").value = version.downloadURL || "";
        $("version-min-os").value = version.minOSVersion || "";
        $("version-sha").value = version.sha256 || "";
        $("version-notes").value = version.localizedDescription || "";
      });
      const remove = document.createElement("button");
      remove.type = "button";
      remove.className = "icon-button";
      remove.textContent = "Remove";
      remove.addEventListener("click", () => removeVersion(index));
      row.append(edit, remove);
      list.appendChild(row);
    });
  }

  function updateFeedIdentityFromForm() {
    feedState.feed.name = $("repo-name").value.trim();
    feedState.feed.identifier = $("repo-identifier").value.trim();
    feedState.feed.subtitle = $("repo-subtitle").value.trim();
    feedState.feed.description = $("repo-description").value.trim();
    feedState.feed.iconURL = $("repo-icon").value.trim();
    feedState.feed.website = $("repo-website").value.trim();
    feedState.feed.tintColor = $("repo-tint").value.trim().replace(/^#/, "").toUpperCase();
  }

  function renderFeed() {
    updateFeedIdentityFromForm();
    const output = cleanObject(feedState.feed);
    $("json-output").textContent = `${JSON.stringify(output, null, 2)}\n`;
    $("json-output-wrap").hidden = false;
    validateFeed(output);
    return output;
  }

  function validateFeed(feed, target = $("validation-output")) {
    const findings = [];
    const fail = (message) => findings.push({ level: "fail", message });
    const warn = (message) => findings.push({ level: "warn", message });
    const pass = (message) => findings.push({ level: "pass", message });

    if (!feed || typeof feed !== "object" || Array.isArray(feed)) {
      fail("The feed root must be a JSON object.");
      showValidation(findings);
      return false;
    }
    if (typeof feed.name === "string" && feed.name.trim()) {
      pass("Repository name is present.");
    } else {
      fail("Repository name is required.");
    }
    if (typeof feed.identifier === "string" && /^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/.test(feed.identifier)) {
      pass("Repository identifier is a reverse-DNS string.");
    } else {
      fail("Repository identifier must be a reverse-DNS string, for example com.example.apps.");
    }
    if (feed.tintColor && !/^[0-9A-Fa-f]{6}$/.test(feed.tintColor)) {
      fail("Tint color must be six hexadecimal digits without a leading hash.");
    } else {
      pass("Tint color is valid.");
    }
    if (feed.iconURL && !isValidHttpsUrl(feed.iconURL)) {
      fail("Repository icon URL must use HTTPS.");
    }
    if (feed.website && !isValidHttpsUrl(feed.website)) {
      fail("Repository website must use HTTPS.");
    }
    if (!Array.isArray(feed.apps)) {
      fail("The apps field must be an array.");
      showValidation(findings);
      return false;
    }
    if (!feed.apps.length) {
      warn("The feed contains no packages yet.");
    }
    const seenBundles = new Set();
    feed.apps.forEach((app, index) => {
      const label = app && app.name ? app.name : `Package ${index + 1}`;
      if (!app || typeof app !== "object") {
        fail(`${label}: package entry must be an object.`);
        return;
      }
      if (!app.name) {
        fail(`${label}: name is required.`);
      }
      if (!app.bundleIdentifier || !isBundleIdentifier(app.bundleIdentifier)) {
        fail(`${label}: a valid bundle identifier is required.`);
      } else if (seenBundles.has(app.bundleIdentifier)) {
        fail(`${label}: duplicate bundle identifier ${app.bundleIdentifier}.`);
      } else {
        seenBundles.add(app.bundleIdentifier);
        pass(`${label}: bundle identifier ${app.bundleIdentifier}.`);
      }
      if (app.iconURL && !isValidHttpsUrl(app.iconURL)) {
        fail(`${label}: icon URL must use HTTPS.`);
      }
      if (typeof app.localizedDescription !== "string" || !app.localizedDescription.trim()) {
        warn(`${label}: a localized description is recommended.`);
      }
      if (!Array.isArray(app.versions) || !app.versions.length) {
        fail(`${label}: at least one version is required.`);
        return;
      }
      const seenVersions = new Set();
      app.versions.forEach((version, versionIndex) => {
        const versionLabel = `${label} ${version && version.version ? version.version : `#${versionIndex + 1}`}`;
        if (!version || typeof version !== "object") {
          fail(`${versionLabel}: version entry must be an object.`);
          return;
        }
        if (!version.version || !isVersion(String(version.version))) {
          fail(`${versionLabel}: a semantic version is required.`);
        } else if (seenVersions.has(version.version)) {
          fail(`${versionLabel}: duplicate version.`);
        } else {
          seenVersions.add(version.version);
        }
        if (!version.downloadURL) {
          fail(`${versionLabel}: download URL is required.`);
        } else if (!isValidHttpsUrl(version.downloadURL)) {
          fail(`${versionLabel}: download URL must use HTTPS.`);
        }
        if (version.size !== undefined && version.size !== "" && (!Number.isFinite(Number(version.size)) || Number(version.size) < 0)) {
          fail(`${versionLabel}: size must be a non-negative number of bytes.`);
        }
        if (version.minOSVersion && !isVersion(String(version.minOSVersion))) {
          fail(`${versionLabel}: minimum OS version is invalid.`);
        }
        if (version.sha256 && !isSha256(version.sha256)) {
          fail(`${versionLabel}: SHA-256 must be 64 hexadecimal characters.`);
        }
        if (!version.localizedDescription) {
          warn(`${versionLabel}: release notes are recommended.`);
        }
      });
      pass(`${label}: ${app.versions.length} version${app.versions.length === 1 ? "" : "s"} inspected.`);
    });
    pass(`Feed contains ${feed.apps.length} package${feed.apps.length === 1 ? "" : "s"}.`);
    showValidation(findings);
    return !findings.some((finding) => finding.level === "fail");
  }

  function showValidation(findings) {
    const list = $("validation-output");
    list.innerHTML = findings
      .map((finding) => `<li class="${finding.level}">${finding.level === "pass" ? "PASS" : finding.level === "warn" ? "WARN" : "FAIL"} · ${escapeHtml(finding.message)}</li>`)
      .join("");
  }

  function decodeJson() {
    const raw = $("json-input").value.trim();
    if (!raw) {
      showValidation([{ level: "fail", message: "Paste an apps.json document to decode." }]);
      return null;
    }
    let parsed;
    try {
      parsed = JSON.parse(raw);
    } catch (error) {
      showValidation([{ level: "fail", message: `JSON parse error: ${error.message}` }]);
      return null;
    }
    const valid = validateFeed(parsed);
    $("json-output").textContent = `${JSON.stringify(parsed, null, 2)}\n`;
    $("json-output-wrap").hidden = false;
    return parsed;
  }

  function loadJsonIntoBuilder() {
    const parsed = decodeJson();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return;
    }
    feedState.feed = {
      name: text(parsed.name),
      identifier: text(parsed.identifier),
      subtitle: text(parsed.subtitle),
      description: text(parsed.description),
      iconURL: text(parsed.iconURL),
      website: text(parsed.website),
      tintColor: text(parsed.tintColor).replace(/^#/, ""),
      apps: Array.isArray(parsed.apps) ? parsed.apps.map((app) => ({
        name: text(app.name),
        bundleIdentifier: text(app.bundleIdentifier),
        developerName: text(app.developerName),
        subtitle: text(app.subtitle),
        localizedDescription: text(app.localizedDescription),
        iconURL: text(app.iconURL),
        category: text(app.category),
        versions: Array.isArray(app.versions) ? app.versions.map((version) => ({
          version: text(version.version),
          date: text(version.date),
          size: Number(version.size || 0),
          downloadURL: text(version.downloadURL),
          minOSVersion: text(version.minOSVersion),
          sha256: text(version.sha256),
          localizedDescription: text(version.localizedDescription),
        })) : [],
      })) : [],
    };
    $("repo-name").value = feedState.feed.name;
    $("repo-identifier").value = feedState.feed.identifier;
    $("repo-subtitle").value = feedState.feed.subtitle;
    $("repo-description").value = feedState.feed.description;
    $("repo-icon").value = feedState.feed.iconURL;
    $("repo-website").value = feedState.feed.website;
    $("repo-tint").value = feedState.feed.tintColor;
    clearAppForm();
    renderFeed();
  }

  function initRepositoryBuilder() {
    feedState.feed = newFeed();
    renderApps();
    renderVersions();
    renderFeed();
    $("save-app").addEventListener("click", saveApp);
    $("new-app").addEventListener("click", clearAppForm);
    $("remove-app").addEventListener("click", removeSelectedApp);
    $("add-version").addEventListener("click", addVersion);
    $("decode-json").addEventListener("click", decodeJson);
    $("load-json").addEventListener("click", loadJsonIntoBuilder);
    $("copy-json").addEventListener("click", () => copyText($("json-output").textContent, $("copy-json")));
    $("download-json").addEventListener("click", () => {
      const output = renderFeed();
      downloadBlob("apps.json", `${JSON.stringify(output, null, 2)}\n`, "application/json");
    });
    ["repo-name", "repo-identifier", "repo-subtitle", "repo-description", "repo-icon", "repo-website", "repo-tint"].forEach((id) => {
      $(id).addEventListener("input", renderFeed);
    });
  }

  /* ------------------------------------------------------------------ *
   * Bootstrap
   * ------------------------------------------------------------------ */

  function boot() {
    const repository = resolveRepository();
    const urls = repositoryUrls(repository);
    applyIdentity(urls);
    initTabs();
    initCommands();
    initSigner();
    initDeviceInspector();
    initRepositoryBuilder();
    if (!window.IyanZignPortalActive) {
      loadRelease(urls);
    }
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot);
  } else {
    boot();
  }
})();
