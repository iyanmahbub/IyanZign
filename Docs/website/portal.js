/* IyanZign portal runtime: theme, localization, simulator, catalogs,
 * setup wizard, local integrity vault, and offline shell registration. */
"use strict";

(() => {
  window.IyanZignPortalActive = true;
  const $ = (id) => document.getElementById(id);
  const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));
  const text = (value) => (value === undefined || value === null ? "" : String(value));
  const STORAGE_KEY = "iyanzign.portal.settings.v1";
  const SOURCE_URL = "https://iyanmahbub.github.io/IyanZign/feeds/apps.json";
  const DEFAULTS = { theme: "auto", channel: "stable", language: "en" };
  const RTL = new Set(["ar"]);

  const I18N = {
    en: {
      nav_overview: "Overview", nav_install: "Install", nav_catalogs: "Sources & IPAs",
      nav_compat: "Compatibility", nav_changelog: "Changelog", nav_security: "Security", nav_faq: "FAQ",
      nav_preview: "Preview", nav_setup: "Setup", nav_verify: "Verify",
      status_checking: "Checking…", settings_open: "Open portal settings",
      preview_eyebrow: "Interactive preview", preview_title: "Four screens. Zero compromises.",
      preview_body: "Explore the app shell exactly as it ships: the home command center, discover, virtual containers, and the certificate pass. The simulator uses the same live release feed as this page.",
      sim_dashboard: "Home", sim_discover: "Discover", sim_containers: "Containers", sim_certificates: "Certificates",
      sim_home_title: "Command Center", sim_discover_title: "Discover", sim_containers_title: "Virtual Containers", sim_certificates_title: "Certificates",
      sim_featured: "Featured", sim_official: "Official catalog", sim_featured_body: "Signed releases, refreshed every night.",
      sim_categories: "Categories", sim_virtual: "Running copies", sim_isolated: "Isolated container",
      sim_containers_body: "Each copy keeps its own bundle identifier, preferences, and storage.",
      sim_pass: "Certificate pass", sim_pass_body: "Expiry, revocation, and the next renewal in one view.",
      preview_f1_title: "Home", preview_f1_body: "One glance shows installed apps, the active release channel, signature health, and the next renewal window.",
      preview_f2_title: "Discover", preview_f2_body: "A featured shelf, sixteen categories, and one merged catalog searchable by name, bundle identifier, or source.",
      preview_f3_title: "Virtual Containers", preview_f3_body: "Two copies of the same app run side by side, each with its own bundle identity, defaults, and data container.",
      preview_f4_title: "Certificates", preview_f4_body: "A pass that shows the signing identity, its expiry, revocation state, and the next scheduled renewal.",
      catalogs_eyebrow: "Catalog explorer", catalogs_title: "Every curated feed, searchable.",
      catalogs_body: "Curated feeds ship inside the app. Search the index, inspect the canonical endpoint, subscribe with a deep link, or scan the QR code on another device.",
      catalogs_search: "Search name, URL, or category…", catalogs_more: "Show more",
      setup_eyebrow: "Setup wizard", setup_title: "Choose your installation path.",
      setup_body: "Pick the tool you already use. The wizard gives you the exact source URL, the deep link, and a QR code — nothing is installed automatically.",
      setup_ours: "IyanZign", setup_ours_body: "Native companion with automatic renewals and local verification.",
      setup_cli: "Command line", setup_cli_body: "One command on macOS, Linux, or Windows; verifies the digest before it installs.",
      setup_manual: "Manual install", setup_manual_body: "Copy the catalog URL into any client that reads a feed, then open it on the device.",
      wizard_ours_body: "Copy the catalog URL into IyanZign, or open the deep link on this device.",
      setup_copy: "Copy URL", setup_open: "Open in app", setup_qr: "Show QR code",
      verify_eyebrow: "Local integrity vault", verify_title: "Verify any package in your browser.",
      verify_body: "Drop an .ipa, .dmg, or .zip below. The file is hashed with Web Crypto on this device and never uploaded. Compare it against the published SHA256SUMS value.",
      verify_drop: "Drop a release artifact here", verify_or: "or choose a file from disk", verify_pick: "Choose file",
      verify_expected: "Expected SHA-256",
      settings_title: "Portal settings", settings_close: "Close settings",
      settings_appearance: "Appearance", settings_appearance_body: "Auto follows your system. OLED Dark is true black.",
      theme_auto: "Auto", theme_light: "Light", theme_dark: "OLED Dark",
      settings_channel: "Release channel", settings_channel_body: "Stable is recommended. Beta and RC include release candidates.",
      channel_stable: "Stable", channel_beta: "Beta / RC",
      settings_language: "Language", settings_language_body: "The portal follows your selection, including right-to-left layout.",
      settings_cache: "Offline cache", settings_cache_unknown: "Checking service worker…", settings_cache_clear: "Clear cached files",
      qr_close: "Close",
      toast_copied: "Copied to clipboard", toast_theme: "Appearance updated", toast_channel: "Channel updated", toast_cache: "Cached files cleared",
      status_online: "All systems normal", status_offline: "Offline — showing cached feed", status_error: "Feed unavailable",
      sim_installed: "Installed", sim_channel: "Channel", sim_next_renewal: "Next renewal", sim_signature: "Signature",
      sim_get: "GET", sim_signed: "Signed", sim_renew: "Renew", sim_search_sources: "Search catalogs",
      sim_cert: "Certificate", sim_import: "Import IPA", sim_sign_now: "Sign now", sim_local: "On-device only",
      wizard_cli_body: "The same bootstrap runs on macOS, Linux, and Windows.",
      wizard_manual_body: "Any client that reads a feed accepts this URL.",
      verify_hashing: "Hashing locally…", verify_match: "Match — the file is byte-for-byte identical to the published digest.",
      verify_mismatch: "Mismatch — do not install this file. Download it again from the official release page.",
      verify_invalid: "Enter a valid 64-character SHA-256 digest to compare.", verify_file_label: "SHA-256",
      catalogs_empty: "No catalogs match your search.", catalogs_verified: "Verified", catalogs_unverified: "Unverified",
      catalogs_apps: "apps", catalogs_subscribe: "Subscribe", catalogs_scan: "QR",
      qr_title: "Scan to subscribe", qr_subtitle: "Point a camera at this code to add the catalog.",
      changelog_eyebrow: "Release history", changelog_title: "Every release, in order.",
      changelog_body: "The timeline below is generated from the published release feed, so it always matches the package the download button serves.",
      changelog_empty: "The first public release is being prepared. Watch the repository for the beta tag.",
      security_eyebrow: "Security model", security_title: "Three pillars. No exceptions.",
      security_body: "The portal is a static site. It carries no analytics, stores nothing on a server, and verifies every package with the browser's own cryptography.",
      faq_eyebrow: "Answers", faq_title: "Frequently asked questions.", faq_body: "Short answers to the questions that arrive most often.",
      toast_track: "Installation track updated", toast_step: "Step updated", toast_consent: "Direct install unlocked",
      toast_github: "Opening the repository",
      palette_open: "Search the portal", palette_close: "Close search",
      palette_placeholder: "Jump to a section, a catalog, or a command…",
      palette_empty: "No section, catalog, or command matches that query.",
      palette_sections: "Section", palette_catalogs: "Catalog", palette_actions: "Action",
    },
    bn: {
      nav_install: "ইনস্টল", nav_preview: "প্রিভিউ", nav_catalogs: "ক্যাটালগ", nav_setup: "সেটআপ", nav_verify: "যাচাই",
      status_checking: "পরীক্ষা হচ্ছে…", settings_open: "পোর্টাল সেটিংস খুলুন",
      preview_eyebrow: "ইন্টার‌্যাক্টিভ প্রিভিউ", preview_title: "চারটি স্ক্রিন। কোনো আপস নয়।",
      preview_body: "অ্যাপের শেল সরাসরি দেখুন: ড্যাশবোর্ড, সাইনার, সোর্স ও সেটিংস। সিমুলেটর এই পাতার লাইভ রিলিজ ফিড ব্যবহার করে।",
      sim_dashboard: "ড্যাশবোর্ড", sim_signer: "সাইনার", sim_sources: "সোর্স", sim_settings: "সেটিংস",
      preview_f1_title: "ড্যাশবোর্ড", preview_f1_body: "ইনস্টল করা অ্যাপ, সক্রিয় চ্যানেল, স্বাক্ষরের অবস্থা ও পরবর্তী রিনিউ এক নজরে দেখুন।",
      preview_f2_title: "সাইনার", preview_f2_body: "IPA আনুন, সংরক্ষিত সার্টিফিকেট বেছে নিন এবং সার্ভারে কিছু না পাঠিয়ে ডিভাইসেই সাইন করুন।",
      preview_f3_title: "সোর্স", preview_f3_body: "কিউরেটেড ক্যাটালগ দেখুন, সম্পূর্ণ সূচিতে খুঁজুন এবং এক ট্যাপে সাবস্ক্রাইব করুন।",
      preview_f4_title: "সেটিংস", preview_f4_body: "চ্যানেল বদলান, ইনস্টল করা বাইনারি যাচাই করুন, সাপোর্ট বান্ডিল এক্সপোর্ট করুন।",
      catalogs_eyebrow: "ক্যাটালগ এক্সপ্লোরার", catalogs_title: "প্রতিটি কিউরেটেড ফিড, অনুসন্ধানযোগ্য।",
      catalogs_body: "সোর্সের সূচি অ্যাপের ভিতরেই আছে। খুঁজুন, এন্ডপয়েন্ট দেখুন, ডিপ লিংকে সাবস্ক্রাইব করুন বা অন্য ডিভাইসে QR স্ক্যান করুন।",
      catalogs_search: "নাম, URL বা বিভাগ খুঁজুন…", catalogs_more: "আরও দেখুন",
      setup_eyebrow: "সেটআপ উইজার্ড", setup_title: "আপনার ইনস্টলেশন পথ বেছে নিন।",
      setup_body: "আপনার ব্যবহৃত টুল বেছে নিন। উইজার্ড সঠিক সোর্স URL, ডিপ লিংক ও QR কোড দেবে — কিছু স্বয়ংক্রিয়ভাবে ইনস্টল হয় না।",
      setup_ours: "IyanZign", setup_ours_body: "স্বয়ংক্রিয় রিনিউ ও লোকাল যাচাইসহ নেটিভ সঙ্গী।",
      setup_cli: "কমান্ড লাইন", setup_cli_body: "macOS, Linux বা Windows-এ একটি কমান্ড; ইনস্টলের আগে ডাইজেস্ট যাচাই করে।",
      setup_manual: "ম্যানুয়াল ইনস্টল", setup_manual_body: "ক্যাটালগ URL কপি করে এমন যেকোনো ক্লায়েন্টে খুলুন, তারপর ডিভাইসে চালু করুন।",
      wizard_ours_body: "ক্যাটালগ URL কপি করে IyanZign-এ দিন, অথবা এই ডিভাইসে ডিপ লিংক খুলুন।",
      setup_copy: "URL কপি", setup_open: "অ্যাপে খুলুন", setup_qr: "QR কোড দেখান",
      verify_eyebrow: "লোকাল ইন্টিগ্রিটি ভল্ট", verify_title: "ব্রাউজারেই যেকোনো প্যাকেজ যাচাই করুন।",
      verify_body: "নিচে .ipa, .dmg বা .zip ছাড়ুন। ফাইলটি Web Crypto দিয়ে এই ডিভাইসে হ্যাশ হয়, কখনও আপলোড হয় না। প্রকাশিত SHA256SUMS-এর সঙ্গে মিলিয়ে দেখুন।",
      verify_drop: "এখানে রিলিজ আর্টিফ্যাক্ট ছাড়ুন", verify_or: "অথবা ডিস্ক থেকে ফাইল বেছে নিন", verify_pick: "ফাইল বাছুন",
      verify_expected: "প্রত্যাশিত SHA-256",
      settings_title: "পোর্টাল সেটিংস", settings_close: "সেটিংস বন্ধ করুন",
      settings_appearance: "চেহারা", settings_appearance_body: "Auto আপনার সিস্টেম অনুসরণ করে। OLED Dark সত্যিকারের কালো।",
      theme_auto: "Auto", theme_light: "লাইট", theme_dark: "OLED ডার্ক",
      settings_channel: "রিলিজ চ্যানেল", settings_channel_body: "Stable প্রস্তাবিত। Beta ও RC-তে রিলিজ ক্যান্ডিডেট থাকে।",
      channel_stable: "Stable", channel_beta: "Beta / RC",
      settings_language: "ভাষা", settings_language_body: "পোর্টাল আপনার পছন্দ অনুসরণ করে, ডান-থেকে-বাম লেআউটসহ।",
      settings_cache: "অফলাইন ক্যাশ", settings_cache_unknown: "সার্вис ওয়ার্কার পরীক্ষা হচ্ছে…", settings_cache_clear: "ক্যাশ করা ফাইল মুছুন",
      qr_close: "বন্ধ",
      toast_copied: "ক্লিপবোর্ডে কপি হয়েছে", toast_theme: "চেহারা হালনাগাদ হয়েছে", toast_channel: "চ্যানেল হালনাগাদ হয়েছে", toast_cache: "ক্যাশ করা ফাইল মুছে গেছে",
      status_online: "সব স্বাভাবিক", status_offline: "অফলাইন — ক্যাশ করা ফিড দেখানো হচ্ছে", status_error: "ফিড পাওয়া যাচ্ছে না",
      sim_installed: "ইনস্টল করা", sim_channel: "চ্যানেল", sim_next_renewal: "পরবর্তী রিনিউ", sim_signature: "স্বাক্ষর",
      sim_get: "পান", sim_signed: "সাইন করা", sim_renew: "রিনিউ", sim_search_sources: "ক্যাটালগ খুঁজুন",
      sim_cert: "সার্টিফিকেট", sim_import: "IPA আনুন", sim_sign_now: "এখন সাইন করুন", sim_local: "শুধু ডিভাইসে",
      wizard_cli_body: "একই বুটস্ট্র্যাপ macOS, Linux ও Windows-এ চলে।",
      wizard_manual_body: "ফিড পড়তে পারে এমন যেকোনো ক্লায়েন্ট এই URL গ্রহণ করে।",
      verify_hashing: "লোকালি হ্যাশ হচ্ছে…", verify_match: "মিলে গেছে — ফাইলটি প্রকাশিত ডাইজেস্টের সঙ্গে হুবহু একই।",
      verify_mismatch: "মিল নেই — এই ফাইল ইনস্টল করবেন না। অফিসিয়াল রিলিজ পাতা থেকে আবার ডাউনলোড করুন।",
      verify_invalid: "তুলনার জন্য ৬৪-অক্ষরের বৈধ SHA-256 ডাইজেস্ট দিন।", verify_file_label: "SHA-256",
      catalogs_empty: "আপনার অনুসন্ধানের সঙ্গে কোনো ক্যাটালগ মিলেনি।", catalogs_verified: "যাচাইকৃত", catalogs_unverified: "অযাচাইকৃত",
      catalogs_apps: "অ্যাপ", catalogs_subscribe: "সাবস্ক্রাইব", catalogs_scan: "QR",
      qr_title: "স্ক্যান করে সাবস্ক্রাইব করুন", qr_subtitle: "ক্যাটালগ যোগ করতে ক্যামেরা এই কোডের দিকে ধরুন।",
      nav_overview: "পরিক্রমা",
      nav_compat: "সামঞ্জস্য",
      nav_changelog: "পরিবর্তন",
      nav_faq: "প্রশ্নোত্তর",
      palette_open: "অনুসন্ধান",
      palette_close: "অনুসন্ধান বন্ধ",
      palette_placeholder: "বিভাগ, ক্যাটালগ ও কমান্ড খুঁজুন",
      sim_discover: "আবিষ্কার",
      sim_containers: "ভার্চুয়াল কন্টেইনার",
      sim_certificates: "সার্টিফিকেট",
      security_eyebrow: "নিরাপত্তা",
      security_title: "শূন্য টেলিমেট্রি, নকশা থেকেই।",
      security_body: "স্বাক্ষর কী কখনো ডিভাইস ছাড়ে না। পোর্টালটি স্ট্যাটিক, পছন্দ আপনার ব্রাউজারে রাখে এবং কোথাও কিছু পাঠায় না।",
      changelog_eyebrow: "পরিবর্তন",
      changelog_title: "প্রতিটি রিলিজ, ক্রমানুসারে।",
      changelog_body: "ট্যাগ করা বিল্ড শেষ হলেই প্রকাশিত রিলিজ ফিড থেকে তালিকা তৈরি হয়।",
      faq_eyebrow: "উত্তর",
      faq_title: "সচরাচর জিজ্ঞাসা।",
      faq_body: "প্রথম ইনস্টলের আগে যে প্রশ্নগুলো আসে তার সংক্ষিপ্ত উত্তর।",
    },
    es: {
      nav_install: "Instalar", nav_preview: "Vista previa", nav_catalogs: "Catálogos", nav_setup: "Configurar", nav_verify: "Verificar",
      status_checking: "Comprobando…", settings_open: "Abrir ajustes del portal",
      preview_eyebrow: "Vista previa interactiva", preview_title: "Cuatro pantallas. Cero concesiones.",
      preview_body: "Explora la app tal como se publica: panel, firmador, fuentes y ajustes. El simulador usa el mismo feed de versiones que esta página.",
      sim_dashboard: "Panel", sim_signer: "Firmador", sim_sources: "Fuentes", sim_settings: "Ajustes",
      preview_f1_title: "Panel", preview_f1_body: "De un vistazo: apps instaladas, canal activo, estado de la firma y próxima renovación.",
      preview_f2_title: "Firmador", preview_f2_body: "Importa un IPA, elige un certificado guardado y firma en el dispositivo sin enviar ni un byte a un servidor.",
      preview_f3_title: "Fuentes", preview_f3_body: "Explora el catálogo seleccionado, busca en el índice completo y suscríbete con un toque.",
      preview_f4_title: "Ajustes", preview_f4_body: "Cambia de canal, verifica el binario instalado, exporta un paquete de soporte redactado y lee la promesa de privacidad.",
      catalogs_eyebrow: "Explorador de catálogos", catalogs_title: "Cada feed seleccionado, con búsqueda.",
      catalogs_body: "El índice de fuentes viaja dentro de la app. Busca, inspecciona el endpoint canónico, suscríbete con un enlace profundo o escanea el QR en otro dispositivo.",
      catalogs_search: "Buscar por nombre, URL o categoría…", catalogs_more: "Mostrar más",
      setup_eyebrow: "Asistente de configuración", setup_title: "Elige tu ruta de instalación.",
      setup_body: "Elige la herramienta que ya usas. El asistente te da la URL exacta, el enlace profundo y un código QR; no se instala nada automáticamente.",
      setup_ours: "IyanZign", setup_ours_body: "Compañero nativo con renovaciones automáticas y verificación local.",
      setup_cli: "Línea de comandos", setup_cli_body: "Un comando en macOS, Linux o Windows; verifica el resumen antes de instalar.",
      setup_manual: "Instalación manual", setup_manual_body: "Copia la URL del catálogo en cualquier cliente que lea un feed y ábrelo en el dispositivo.",
      wizard_ours_body: "Copia la URL del catálogo en IyanZign o abre el enlace profundo en este dispositivo.",
      setup_copy: "Copiar URL", setup_open: "Abrir en la app", setup_qr: "Mostrar QR",
      verify_eyebrow: "Caja de integridad local", verify_title: "Verifica cualquier paquete en tu navegador.",
      verify_body: "Suelta un .ipa, .dmg o .zip. El archivo se procesa con Web Crypto en este dispositivo y nunca se sube. Compáralo con el valor publicado en SHA256SUMS.",
      verify_drop: "Suelta aquí un artefacto de versión", verify_or: "o elige un archivo del disco", verify_pick: "Elegir archivo",
      verify_expected: "SHA-256 esperado",
      settings_title: "Ajustes del portal", settings_close: "Cerrar ajustes",
      settings_appearance: "Apariencia", settings_appearance_body: "Auto sigue tu sistema. OLED Dark es negro puro.",
      theme_auto: "Auto", theme_light: "Claro", theme_dark: "OLED oscuro",
      settings_channel: "Canal de versiones", settings_channel_body: "Stable es el recomendado. Beta y RC incluyen candidatas.",
      channel_stable: "Stable", channel_beta: "Beta / RC",
      settings_language: "Idioma", settings_language_body: "El portal sigue tu selección, incluido el diseño de derecha a izquierda.",
      settings_cache: "Caché sin conexión", settings_cache_unknown: "Comprobando service worker…", settings_cache_clear: "Borrar archivos en caché",
      qr_close: "Cerrar",
      toast_copied: "Copiado al portapapeles", toast_theme: "Apariencia actualizada", toast_channel: "Canal actualizado", toast_cache: "Caché borrada",
      status_online: "Todo normal", status_offline: "Sin conexión — mostrando feed en caché", status_error: "Feed no disponible",
      sim_installed: "Instaladas", sim_channel: "Canal", sim_next_renewal: "Próxima renovación", sim_signature: "Firma",
      sim_get: "OBTENER", sim_signed: "Firmado", sim_renew: "Renovar", sim_search_sources: "Buscar catálogos",
      sim_cert: "Certificado", sim_import: "Importar IPA", sim_sign_now: "Firmar ahora", sim_local: "Solo en el dispositivo",
      wizard_cli_body: "El mismo arranque funciona en macOS, Linux y Windows.",
      wizard_manual_body: "Cualquier cliente que lea un feed acepta esta URL.",
      verify_hashing: "Calculando localmente…", verify_match: "Coincide: el archivo es idéntico byte a byte al resumen publicado.",
      verify_mismatch: "No coincide: no instales este archivo. Descárgalo de nuevo desde la página oficial.",
      verify_invalid: "Introduce un resumen SHA-256 válido de 64 caracteres para comparar.", verify_file_label: "SHA-256",
      catalogs_empty: "Ningún catálogo coincide con tu búsqueda.", catalogs_verified: "Verificado", catalogs_unverified: "Sin verificar",
      catalogs_apps: "apps", catalogs_subscribe: "Suscribirse", catalogs_scan: "QR",
      qr_title: "Escanea para suscribirte", qr_subtitle: "Apunta la cámara a este código para añadir el catálogo.",
      nav_overview: "Resumen",
      nav_compat: "Compatibilidad",
      nav_changelog: "Cambios",
      nav_faq: "Preguntas",
      palette_open: "Buscar",
      palette_close: "Cerrar búsqueda",
      palette_placeholder: "Buscar secciones, catálogos y comandos",
      sim_discover: "Descubrir",
      sim_containers: "Contenedores virtuales",
      sim_certificates: "Certificados",
      security_eyebrow: "Seguridad",
      security_title: "Cero telemetría, por diseño.",
      security_body: "Las claves de firma nunca salen del dispositivo. El portal es estático, guarda sus preferencias en el navegador y no envía nada.",
      changelog_eyebrow: "Cambios",
      changelog_title: "Cada versión, en orden.",
      changelog_body: "Las entradas se generan desde el feed publicado en cuanto termina una compilación etiquetada.",
      faq_eyebrow: "Respuestas",
      faq_title: "Preguntas frecuentes.",
      faq_body: "Respuestas breves a las dudas que surgen antes de la primera instalación.",
    },
    ar: {
      nav_install: "تثبيت", nav_preview: "معاينة", nav_catalogs: "الفهارس", nav_setup: "الإعداد", nav_verify: "تحقق",
      status_checking: "جارٍ الفحص…", settings_open: "فتح إعدادات البوابة",
      preview_eyebrow: "معاينة تفاعلية", preview_title: "أربع شاشات. بلا تنازلات.",
      preview_body: "استكشف التطبيق كما يُشحن: لوحة المعلومات، الموقّع، المصادر، والإعدادات. يستخدم المحاكي خلاصة الإصدارات نفسها.",
      sim_dashboard: "الرئيسية", sim_signer: "الموقّع", sim_sources: "المصادر", sim_settings: "الإعدادات",
      preview_f1_title: "الرئيسية", preview_f1_body: "كل شيء بنظرة واحدة: التطبيقات المثبتة، القناة النشطة، حالة التوقيع، وموعد التجديد التالي.",
      preview_f2_title: "الموقّع", preview_f2_body: "استورد IPA، اختر شهادة محفوظة، ووقّع على الجهاز دون إرسال أي بايت إلى خادم.",
      preview_f3_title: "المصادر", preview_f3_body: "تصفح الفهرس المنسق، ابحث في الفهرس الكامل، واشترك بلمسة واحدة.",
      preview_f4_title: "الإعدادات", preview_f4_body: "بدّل القنوات، تحقق من الثنائي المثبت، صدّر حزمة دعم منقحة، واقرأ وعد الخصوصية.",
      catalogs_eyebrow: "مستكشف الفهارس", catalogs_title: "كل خلاصة منسقة، قابلة للبحث.",
      catalogs_body: "فهرس المصادر يأتي داخل التطبيق. ابحث، افحص العنوان القانوني، اشترك عبر رابط عميق، أو امسح رمز QR على جهاز آخر.",
      catalogs_search: "ابحث بالاسم أو URL أو الفئة…", catalogs_more: "عرض المزيد",
      setup_eyebrow: "معالج الإعداد", setup_title: "اختر مسار التثبيت.",
      setup_body: "اختر الأداة التي تستخدمها. يمنحك المعالج عنوان المصدر، الرابط العميق، ورمز QR — دون تثبيت تلقائي.",
      setup_ours: "IyanZign", setup_ours_body: "رفيق أصلي مع تجديد تلقائي وتحقق محلي.",
      setup_cli: "سطر الأوامر", setup_cli_body: "أمر واحد على macOS أو Linux أو Windows؛ يتحقق من البصمة قبل التثبيت.",
      setup_manual: "تثبيت يدوي", setup_manual_body: "انسخ عنوان الكتالوج في أي عميل يقرأ التغذية، ثم افتحه على الجهاز.",
      wizard_ours_body: "انسخ عنوان الفهرس إلى IyanZign، أو افتح الرابط العميق على هذا الجهاز.",
      setup_copy: "نسخ العنوان", setup_open: "فتح في التطبيق", setup_qr: "عرض رمز QR",
      verify_eyebrow: "خزنة السلامة المحلية", verify_title: "تحقق من أي حزمة في متصفحك.",
      verify_body: "أفلت ملف .ipa أو .dmg أو .zip أدناه. يُحسب التجزئة بواسطة Web Crypto على هذا الجهاز ولا يُرفع أبدًا. قارنه بقيمة SHA256SUMS المنشورة.",
      verify_drop: "أفلت أثر الإصدار هنا", verify_or: "أو اختر ملفًا من القرص", verify_pick: "اختر ملفًا",
      verify_expected: "SHA-256 المتوقع",
      settings_title: "إعدادات البوابة", settings_close: "إغلاق الإعدادات",
      settings_appearance: "المظهر", settings_appearance_body: "تلقائي يتبع نظامك. OLED داكن هو الأسود الحقيقي.",
      theme_auto: "تلقائي", theme_light: "فاتح", theme_dark: "OLED داكن",
      settings_channel: "قناة الإصدار", settings_channel_body: "Stable موصى به. تتضمن Beta وRC إصدارات مرشحة.",
      channel_stable: "Stable", channel_beta: "Beta / RC",
      settings_language: "اللغة", settings_language_body: "تتبع البوابة اختيارك، بما في ذلك تخطيط من اليمين إلى اليسار.",
      settings_cache: "ذاكرة التخزين دون اتصال", settings_cache_unknown: "جارٍ فحص service worker…", settings_cache_clear: "مسح الملفات المخزنة",
      qr_close: "إغلاق",
      toast_copied: "تم النسخ إلى الحافظة", toast_theme: "تم تحديث المظهر", toast_channel: "تم تحديث القناة", toast_cache: "تم مسح الملفات المخزنة",
      status_online: "كل شيء طبيعي", status_offline: "دون اتصال — عرض الخلاصة المخزنة", status_error: "الخلاصة غير متاحة",
      sim_installed: "مثبتة", sim_channel: "القناة", sim_next_renewal: "التجديد التالي", sim_signature: "التوقيع",
      sim_get: "تنزيل", sim_signed: "موقّع", sim_renew: "تجديد", sim_search_sources: "بحث الفهارس",
      sim_cert: "الشهادة", sim_import: "استيراد IPA", sim_sign_now: "وقّع الآن", sim_local: "على الجهاز فقط",
      wizard_cli_body: "نفس أداة الإعداد تعمل على macOS وLinux وWindows.",
      wizard_manual_body: "أي عميل يقرأ التغذية يقبل هذا العنوان.",
      verify_hashing: "جارٍ التجزئة محليًا…", verify_match: "تطابق — الملف مطابق تمامًا للقيمة المنشورة.",
      verify_mismatch: "عدم تطابق — لا تثبت هذا الملف. نزّله مجددًا من صفحة الإصدار الرسمية.",
      verify_invalid: "أدخل قيمة SHA-256 صالحة من 64 حرفًا للمقارنة.", verify_file_label: "SHA-256",
      catalogs_empty: "لا توجد فهارس تطابق بحثك.", catalogs_verified: "موثّق", catalogs_unverified: "غير موثّق",
      catalogs_apps: "تطبيقات", catalogs_subscribe: "اشتراك", catalogs_scan: "QR",
      qr_title: "امسح للاشتراك", qr_subtitle: "وجّه الكاميرا إلى هذا الرمز لإضافة الفهرس.",
      nav_overview: "نظرة عامة",
      nav_compat: "التوافق",
      nav_changelog: "سجل التغييرات",
      nav_faq: "الأسئلة",
      palette_open: "بحث",
      palette_close: "إغلاق البحث",
      palette_placeholder: "ابحث في الأقسام والكتالوجات والأوامر",
      sim_discover: "اكتشاف",
      sim_containers: "حاويات افتراضية",
      sim_certificates: "الشهادات",
      security_eyebrow: "الأمان",
      security_title: "بلا قياسات، بالتصميم.",
      security_body: "لا تغادر مفاتيح التوقيع الجهاز أبدًا. البوابة ثابتة، وتحفظ تفضيلاتك في متصفحك، ولا ترسل شيئًا إلى أي مكان.",
      changelog_eyebrow: "سجل التغييرات",
      changelog_title: "كل إصدار، بالترتيب.",
      changelog_body: "تُبنى الإدخالات من التغذية المنشورة فور انتهاء بناء موسوم.",
      faq_eyebrow: "إجابات",
      faq_title: "الأسئلة الشائعة.",
      faq_body: "إجابات قصيرة عن الأسئلة التي تظهر قبل أول تثبيت.",
    },
    ja: {
      nav_install: "インストール", nav_preview: "プレビュー", nav_catalogs: "カタログ", nav_setup: "セットアップ", nav_verify: "検証",
      status_checking: "確認中…", settings_open: "ポータル設定を開く",
      preview_eyebrow: "インタラクティブプレビュー", preview_title: "4つの画面。妥協なし。",
      preview_body: "出荷時のアプリシェルをそのまま体験：ダッシュボード、署名、ソース、設定。シミュレータはこのページと同じリリースフィードを使います。",
      sim_dashboard: "ホーム", sim_signer: "署名", sim_sources: "ソース", sim_settings: "設定",
      preview_f1_title: "ダッシュボード", preview_f1_body: "インストール済みアプリ、チャンネル、署名の状態、次の更新時期を一目で。",
      preview_f2_title: "署名", preview_f2_body: "IPAを読み込み、保存済み証明書を選び、サーバーに送らず端末内で署名。",
      preview_f3_title: "ソース", preview_f3_body: "厳選カタログを閲覧し、全索引を検索し、ワンタップで購読。",
      preview_f4_title: "設定", preview_f4_body: "チャンネル切替、インストール済みバイナリの検証、サポートバンドルの書き出し。",
      catalogs_eyebrow: "カタログエクスプローラ", catalogs_title: "厳選フィードをすべて検索。",
      catalogs_body: "ソース索引はアプリに同梱。検索、正規エンドポイントの確認、ディープリンク購読、別端末でのQR読み取りが可能です。",
      catalogs_search: "名前、URL、カテゴリで検索…", catalogs_more: "もっと見る",
      setup_eyebrow: "セットアップウィザード", setup_title: "インストール方法を選択。",
      setup_body: "使用中のツールを選択してください。ソースURL、ディープリンク、QRコードを表示します。自動インストールはしません。",
      setup_ours: "IyanZign", setup_ours_body: "自動更新とローカル検証を備えたネイティブコンパニオン。",
      setup_cli: "コマンドライン", setup_cli_body: "macOS、Linux、Windows で 1 行。インストール前にダイジェストを検証します。",
      setup_manual: "手動インストール", setup_manual_body: "カタログ URL をフィード対応のクライアントに貼り付け、デバイスで開きます。",
      wizard_ours_body: "カタログURLをIyanZignにコピーするか、この端末でディープリンクを開きます。",
      setup_copy: "URLをコピー", setup_open: "アプリで開く", setup_qr: "QRコードを表示",
      verify_eyebrow: "ローカル整合性ボールト", verify_title: "ブラウザで任意のパッケージを検証。",
      verify_body: ".ipa、.dmg、.zipをドロップ。Web Cryptoでこの端末内だけでハッシュ化し、公開されたSHA256SUMSと比較します。",
      verify_drop: "リリース成果物をここにドロップ", verify_or: "またはディスクからファイルを選択", verify_pick: "ファイルを選択",
      verify_expected: "期待するSHA-256",
      settings_title: "ポータル設定", settings_close: "設定を閉じる",
      settings_appearance: "外観", settings_appearance_body: "Autoはシステムに追従。OLEDダークは純粋な黒です。",
      theme_auto: "Auto", theme_light: "ライト", theme_dark: "OLEDダーク",
      settings_channel: "リリースチャンネル", settings_channel_body: "Stable推奨。BetaとRCにはリリース候補が含まれます。",
      channel_stable: "Stable", channel_beta: "Beta / RC",
      settings_language: "言語", settings_language_body: "右から左へのレイアウトを含め、選択に従います。",
      settings_cache: "オフラインキャッシュ", settings_cache_unknown: "Service Workerを確認中…", settings_cache_clear: "キャッシュを削除",
      qr_close: "閉じる",
      toast_copied: "クリップボードにコピーしました", toast_theme: "外観を更新しました", toast_channel: "チャンネルを更新しました", toast_cache: "キャッシュを削除しました",
      status_online: "正常です", status_offline: "オフライン — キャッシュを表示中", status_error: "フィードを取得できません",
      sim_installed: "インストール済み", sim_channel: "チャンネル", sim_next_renewal: "次の更新", sim_signature: "署名",
      sim_get: "入手", sim_signed: "署名済み", sim_renew: "更新", sim_search_sources: "カタログを検索",
      sim_cert: "証明書", sim_import: "IPAを読み込む", sim_sign_now: "今すぐ署名", sim_local: "端末内のみ",
      wizard_cli_body: "同じブートストラップが macOS、Linux、Windows で動作します。",
      wizard_manual_body: "フィードを読むクライアントならこの URL を使えます。",
      verify_hashing: "ローカルでハッシュ計算中…", verify_match: "一致 — ファイルは公開ダイジェストと完全に同一です。",
      verify_mismatch: "不一致 — このファイルをインストールしないでください。公式ページから再取得してください。",
      verify_invalid: "比較するには64文字の有効なSHA-256を入力してください。", verify_file_label: "SHA-256",
      catalogs_empty: "検索に一致するカタログはありません。", catalogs_verified: "確認済み", catalogs_unverified: "未確認",
      catalogs_apps: "アプリ", catalogs_subscribe: "購読", catalogs_scan: "QR",
      qr_title: "スキャンして購読", qr_subtitle: "カメラをコードに向けるとカタログを追加できます。",
      nav_overview: "概要",
      nav_compat: "互換性",
      nav_changelog: "変更履歴",
      nav_faq: "よくある質問",
      palette_open: "検索",
      palette_close: "検索を閉じる",
      palette_placeholder: "セクション、カタログ、コマンドを検索",
      sim_discover: "見つける",
      sim_containers: "仮想コンテナ",
      sim_certificates: "証明書",
      security_eyebrow: "セキュリティ",
      security_title: "設計からしてゼロテレメトリ。",
      security_body: "署名鍵がデバイスの外に出ることはありません。ポータルは静的で、設定はブラウザに保存し、どこにも送信しません。",
      changelog_eyebrow: "変更履歴",
      changelog_title: "すべてのリリースを順番に。",
      changelog_body: "タグ付きビルドが完了した時点で、公開フィードから項目を生成します。",
      faq_eyebrow: "回答",
      faq_title: "よくある質問。",
      faq_body: "最初のインストール前によく出る疑問への短い回答。",
    },
    fr: {
      nav_install: "Installer", nav_preview: "Aperçu", nav_catalogs: "Catalogues", nav_setup: "Configuration", nav_verify: "Vérifier",
      status_checking: "Vérification…", settings_open: "Ouvrir les réglages du portail",
      preview_eyebrow: "Aperçu interactif", preview_title: "Quatre écrans. Zéro compromis.",
      preview_body: "Explorez l’app telle qu’elle est livrée : tableau de bord, signature, sources et réglages. Le simulateur utilise le même flux de versions que cette page.",
      sim_dashboard: "Accueil", sim_signer: "Signature", sim_sources: "Sources", sim_settings: "Réglages",
      preview_f1_title: "Tableau de bord", preview_f1_body: "Apps installées, canal actif, état de signature et prochain renouvellement en un coup d’œil.",
      preview_f2_title: "Signature", preview_f2_body: "Importez un IPA, choisissez un certificat enregistré et signez sur l’appareil sans envoyer un octet à un serveur.",
      preview_f3_title: "Sources", preview_f3_body: "Parcourez le catalogue, recherchez dans l’index complet et abonnez-vous en un geste.",
      preview_f4_title: "Réglages", preview_f4_body: "Changez de canal, vérifiez le binaire installé, exportez un bundle d’assistance expurgé et lisez la promesse de confidentialité.",
      catalogs_eyebrow: "Explorateur de catalogues", catalogs_title: "Chaque flux sélectionné, consultable.",
      catalogs_body: "L’index des sources est intégré à l’app. Recherchez, inspectez le point d’accès canonique, abonnez-vous par lien profond ou scannez le QR sur un autre appareil.",
      catalogs_search: "Rechercher nom, URL ou catégorie…", catalogs_more: "Afficher plus",
      setup_eyebrow: "Assistant de configuration", setup_title: "Choisissez votre mode d’installation.",
      setup_body: "Choisissez l’outil que vous utilisez. L’assistant fournit l’URL exacte, le lien profond et un QR code — rien ne s’installe automatiquement.",
      setup_ours: "IyanZign", setup_ours_body: "Compagnon natif avec renouvellements automatiques et vérification locale.",
      setup_cli: "Ligne de commande", setup_cli_body: "Une commande sur macOS, Linux ou Windows ; vérifie l’empreinte avant l’installation.",
      setup_manual: "Installation manuelle", setup_manual_body: "Copiez l’URL du catalogue dans un client qui lit un flux, puis ouvrez-la sur l’appareil.",
      wizard_ours_body: "Copiez l’URL du catalogue dans IyanZign, ou ouvrez le lien profond sur cet appareil.",
      setup_copy: "Copier l’URL", setup_open: "Ouvrir dans l’app", setup_qr: "Afficher le QR code",
      verify_eyebrow: "Coffre d’intégrité local", verify_title: "Vérifiez n’importe quel paquet dans votre navigateur.",
      verify_body: "Déposez un .ipa, .dmg ou .zip. Le fichier est haché avec Web Crypto sur cet appareil et n’est jamais téléversé. Comparez-le à la valeur SHA256SUMS publiée.",
      verify_drop: "Déposez un artefact de version ici", verify_or: "ou choisissez un fichier sur le disque", verify_pick: "Choisir un fichier",
      verify_expected: "SHA-256 attendu",
      settings_title: "Réglages du portail", settings_close: "Fermer les réglages",
      settings_appearance: "Apparence", settings_appearance_body: "Auto suit votre système. OLED Dark est un noir pur.",
      theme_auto: "Auto", theme_light: "Clair", theme_dark: "OLED sombre",
      settings_channel: "Canal de version", settings_channel_body: "Stable est recommandé. Beta et RC incluent les candidates.",
      channel_stable: "Stable", channel_beta: "Beta / RC",
      settings_language: "Langue", settings_language_body: "Le portail suit votre choix, y compris la mise en page de droite à gauche.",
      settings_cache: "Cache hors ligne", settings_cache_unknown: "Vérification du service worker…", settings_cache_clear: "Effacer les fichiers en cache",
      qr_close: "Fermer",
      toast_copied: "Copié dans le presse-papiers", toast_theme: "Apparence mise à jour", toast_channel: "Canal mis à jour", toast_cache: "Cache effacé",
      status_online: "Tout est normal", status_offline: "Hors ligne — flux en cache affiché", status_error: "Flux indisponible",
      sim_installed: "Installées", sim_channel: "Canal", sim_next_renewal: "Prochain renouvellement", sim_signature: "Signature",
      sim_get: "OBTENIR", sim_signed: "Signé", sim_renew: "Renouveler", sim_search_sources: "Rechercher des catalogues",
      sim_cert: "Certificat", sim_import: "Importer un IPA", sim_sign_now: "Signer maintenant", sim_local: "Sur l’appareil uniquement",
      wizard_cli_body: "Le même amorçage fonctionne sur macOS, Linux et Windows.",
      wizard_manual_body: "Tout client qui lit un flux accepte cette URL.",
      verify_hashing: "Hachage local en cours…", verify_match: "Correspondance — le fichier est identique à l’empreinte publiée.",
      verify_mismatch: "Non-correspondance — n’installez pas ce fichier. Téléchargez-le à nouveau depuis la page officielle.",
      verify_invalid: "Saisissez une empreinte SHA-256 valide de 64 caractères pour comparer.", verify_file_label: "SHA-256",
      catalogs_empty: "Aucun catalogue ne correspond à votre recherche.", catalogs_verified: "Vérifié", catalogs_unverified: "Non vérifié",
      catalogs_apps: "apps", catalogs_subscribe: "S’abonner", catalogs_scan: "QR",
      qr_title: "Scannez pour vous abonner", qr_subtitle: "Pointez un appareil photo vers ce code pour ajouter le catalogue.",
      nav_overview: "Aperçu",
      nav_compat: "Compatibilité",
      nav_changelog: "Nouveautés",
      nav_faq: "FAQ",
      palette_open: "Rechercher",
      palette_close: "Fermer la recherche",
      palette_placeholder: "Rechercher sections, catalogues et commandes",
      sim_discover: "Découvrir",
      sim_containers: "Conteneurs virtuels",
      sim_certificates: "Certificats",
      security_eyebrow: "Sécurité",
      security_title: "Zéro télémétrie, par construction.",
      security_body: "Les clés de signature ne quittent jamais l’appareil. Le portail est statique, garde ses préférences dans votre navigateur et n’envoie rien.",
      changelog_eyebrow: "Nouveautés",
      changelog_title: "Chaque version, dans l’ordre.",
      changelog_body: "Les entrées sont produites depuis le flux publié dès qu’une compilation étiquetée se termine.",
      faq_eyebrow: "Réponses",
      faq_title: "Questions fréquentes.",
      faq_body: "Des réponses courtes aux questions qui précèdent la première installation.",
    },
  };

  function loadSettings() {
    try {
      const stored = JSON.parse(localStorage.getItem(STORAGE_KEY) || "{}");
      return {
        theme: ["auto", "light", "dark"].includes(stored.theme) ? stored.theme : DEFAULTS.theme,
        channel: ["stable", "beta"].includes(stored.channel) ? stored.channel : DEFAULTS.channel,
        language: Object.prototype.hasOwnProperty.call(I18N, stored.language) ? stored.language : DEFAULTS.language,
      };
    } catch (error) {
      return { ...DEFAULTS };
    }
  }

  let settings = loadSettings();

  function saveSettings() {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
    } catch (error) {
      /* Storage can be disabled; the portal still works for this session. */
    }
  }

  function tr(key) {
    const pack = I18N[settings.language] || I18N.en;
    return pack[key] || I18N.en[key] || key;
  }

  function applyLanguage() {
    document.documentElement.lang = settings.language;
    document.documentElement.dir = RTL.has(settings.language) ? "rtl" : "ltr";
    $$("[data-i18n]").forEach((element) => {
      const value = tr(element.dataset.i18n);
      if (value) element.textContent = value;
    });
    $$("[data-i18n-placeholder]").forEach((element) => {
      element.placeholder = tr(element.dataset.i18nPlaceholder);
    });
    $$("[data-i18n-aria]").forEach((element) => {
      element.setAttribute("aria-label", tr(element.dataset.i18nAria));
    });
  }

  function effectiveTheme() {
    if (settings.theme === "auto") {
      return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
    }
    return settings.theme;
  }

  function applyTheme() {
    document.documentElement.dataset.theme = effectiveTheme();
    $$("[data-theme-value]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.themeValue === settings.theme));
    });
  }

  function applyChannelButtons() {
    $$("[data-channel-value]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.channelValue === settings.channel));
    });
  }

  function toast(message) {
    const element = $("toast");
    if (!element) return;
    element.textContent = message;
    element.classList.add("show");
    window.clearTimeout(toast.timer);
    toast.timer = window.setTimeout(() => element.classList.remove("show"), 2200);
  }

  async function copyText(value) {
    const content = text(value);
    if (!content) return;
    try {
      await navigator.clipboard.writeText(content);
    } catch (error) {
      const helper = document.createElement("textarea");
      helper.value = content;
      helper.setAttribute("readonly", "");
      helper.style.position = "fixed";
      helper.style.opacity = "0";
      document.body.appendChild(helper);
      helper.select();
      document.execCommand("copy");
      helper.remove();
    }
    toast(tr("toast_copied"));
  }

  function openDrawer() {
    $("settings-drawer").classList.add("open");
    $("settings-backdrop").classList.add("open");
    $("settings-drawer").setAttribute("aria-hidden", "false");
    $("close-settings").focus();
  }

  function closeDrawer() {
    $("settings-drawer").classList.remove("open");
    $("settings-backdrop").classList.remove("open");
    $("settings-drawer").setAttribute("aria-hidden", "true");
  }

  function initSettings() {
    applyTheme();
    applyLanguage();
    applyChannelButtons();
    $("language-select").value = settings.language;
    $("open-settings").addEventListener("click", openDrawer);
    $("close-settings").addEventListener("click", closeDrawer);
    $("settings-backdrop").addEventListener("click", closeDrawer);
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape") {
        closeDrawer();
        if ($("qr-dialog").open) $("qr-dialog").close();
      }
    });
    $$("[data-theme-value]").forEach((button) => {
      button.addEventListener("click", () => {
        settings.theme = button.dataset.themeValue;
        saveSettings();
        applyTheme();
        toast(tr("toast_theme"));
      });
    });
    $$("[data-channel-value]").forEach((button) => {
      button.addEventListener("click", () => {
        settings.channel = button.dataset.channelValue;
        saveSettings();
        applyChannelButtons();
        toast(tr("toast_channel"));
        loadChannelRelease();
      });
    });
    $("language-select").addEventListener("change", (event) => {
      settings.language = event.target.value;
      saveSettings();
      applyLanguage();
      renderSimulator(currentScreen);
      renderCatalogs();
      renderWizard();
    });
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    if (media.addEventListener) {
      media.addEventListener("change", () => {
        if (settings.theme === "auto") applyTheme();
      });
    }
    $("clear-cache").addEventListener("click", async () => {
      if ("caches" in window) {
        const keys = await caches.keys();
        await Promise.all(keys.map((key) => caches.delete(key)));
      }
      toast(tr("toast_cache"));
    });
  }

  /* ------------------------------------------------------------------ *
   * Live status and channel-aware release
   * ------------------------------------------------------------------ */

  function setStatusPill(state, key) {
    const pill = $("portal-status");
    if (!pill) return;
    pill.classList.remove("offline", "error");
    if (state !== "online") pill.classList.add(state);
    const label = $("portal-status-text");
    if (!label) return;
    label.textContent = tr(key);
    label.dataset.i18n = key;
  }

  async function loadChannelRelease() {
    try {
      const response = await fetch("../feeds/releases.json", { credentials: "omit", cache: "no-cache" });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const feed = await response.json();
      const entries = Array.isArray(feed.releases) ? feed.releases : [];
      const stable = entries.find((entry) => entry.channel === "stable");
      const prerelease = entries.find((entry) => entry.channel !== "stable");
      let selected = settings.channel === "beta" ? (prerelease || stable) : (stable || prerelease);
      if (!selected) {
        const catalogResponse = await fetch("../feeds/apps.json", { credentials: "omit", cache: "no-cache" });
        if (!catalogResponse.ok) throw new Error("No release entries");
        const catalog = await catalogResponse.json();
        const app = Array.isArray(catalog.apps) ? catalog.apps[0] : null;
        const version = app && Array.isArray(app.versions) ? app.versions[0] : null;
        if (!version) throw new Error("No release entries");
        selected = {
          version: version.version,
          date: version.date,
          artifacts: [{
            platform: "iOS",
            url: version.downloadURL,
            size: version.size,
            sha256: version.sha256,
          }],
        };
      }
      $("release-version").textContent = text(selected.version) || "Unavailable";
      $("release-date").textContent = selected.date ? new Date(selected.date).toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" }) : "Unavailable";
      const artifact = Array.isArray(selected.artifacts) ? selected.artifacts.find((item) => item.platform === "iOS") : null;
      if (artifact) {
        $("release-size").textContent = Number(artifact.size) > 0 ? formatBytes(Number(artifact.size)) : "Published";
        $("release-checksum").textContent = text(artifact.sha256) || "Not published";
        const download = $("download-ipa");
        if (artifact.url) {
          download.href = artifact.url;
          download.dataset.resolved = "true";
        }
        const copy = $("copy-checksum");
        if (artifact.sha256) {
          copy.disabled = false;
          copy.onclick = () => copyText(artifact.sha256);
        }
      }
      renderTimeline(entries, settings.channel);
      setStatusPill("online", "status_online");
    } catch (error) {
      renderTimeline([]);
      setStatusPill(navigator.onLine ? "error" : "offline", navigator.onLine ? "status_error" : "status_offline");
    }
  }

  function formatBytes(bytes) {
    if (!Number.isFinite(bytes) || bytes <= 0) return "0 B";
    const units = ["B", "KB", "MB", "GB"];
    const index = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
    const value = bytes / Math.pow(1024, index);
    return `${value.toFixed(value >= 10 || index === 0 ? 0 : 1)} ${units[index]}`;
  }

  /* ------------------------------------------------------------------ *
   * Interactive simulator
   * ------------------------------------------------------------------ */

  let currentScreen = "dashboard";
  let simulatorVersion = "1.0.0-beta.1";

  function simRow(name, meta, action) {
    return `<div class="sim-row"><div class="sim-icon" aria-hidden="true"></div><div class="sim-grow"><div class="sim-name">${name}</div><div class="sim-meta">${meta}</div></div><span class="sim-pill">${action}</span></div>`;
  }

  function renderSimulator(screen) {
    currentScreen = screen;
    $$(".sim-tabbar [role=tab]").forEach((button) => {
      button.setAttribute("aria-selected", String(button.dataset.screen === screen));
    });
    const channelLabel = settings.channel === "beta" ? tr("channel_beta") : tr("channel_stable");
    const screens = {
      dashboard: `
        <div class="sim-title">${tr("sim_home_title")}</div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_installed")}</div>
          <div class="sim-value">3</div>
          ${simRow("IyanZign", simulatorVersion, tr("sim_signed"))}
          ${simRow("Aperture", "2.1.0", tr("sim_renew"))}
        </div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_channel")}</div>
          <div class="sim-value">${channelLabel}</div>
          <div class="sim-meta">${tr("sim_next_renewal")}: 6d 21h</div>
        </div>`,
      discover: `
        <div class="sim-title">${tr("sim_discover_title")}</div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_featured")}</div>
          <div class="sim-value">${tr("sim_official")}</div>
          <div class="sim-meta">${tr("sim_featured_body")}</div>
        </div>
        <div class="sim-card">
          ${simRow(tr("sim_sources"), Number(Array.isArray(catalogs) ? catalogs.length : 0) + " " + tr("catalogs_apps"), tr("sim_get"))}
          ${simRow(tr("sim_categories"), "16", tr("sim_search_sources"))}
        </div>`,
      containers: `
        <div class="sim-title">${tr("sim_containers_title")}</div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_virtual")}</div>
          <div class="sim-value">2</div>
          ${simRow("IyanZign", tr("sim_isolated"), tr("sim_signed"))}
          ${simRow("IyanZign Beta", tr("sim_isolated"), tr("sim_renew"))}
        </div>
        <div class="sim-card">
          <div class="sim-meta">${tr("sim_containers_body")}</div>
        </div>`,
      certificates: `
        <div class="sim-title">${tr("sim_certificates_title")}</div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_cert")}</div>
          <div class="sim-value">IyanZign Dev</div>
          <div class="sim-meta">${tr("sim_local")}</div>
        </div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_pass")}</div>
          <div class="sim-value">${channelLabel}</div>
          <div class="sim-meta">${tr("sim_pass_body")}</div>
        </div>`,
      settings: `
        <div class="sim-title">${tr("sim_settings")}</div>
        <div class="sim-card">
          <div class="sim-label">${tr("sim_channel")}</div>
          <div class="sim-value">${channelLabel}</div>
        </div>
        <div class="sim-card">
          ${simRow(tr("sim_signature"), "SHA-256", tr("sim_signed"))}
          ${simRow(tr("settings_language"), settings.language.toUpperCase(), "›")}
          ${simRow(tr("settings_appearance"), settings.theme, "›")}
        </div>`,
    };
    $("sim-content").innerHTML = screens[screen] || screens.dashboard;
    const now = new Date();
    $("sim-clock").textContent = `${now.getHours() % 12 || 12}:${String(now.getMinutes()).padStart(2, "0")}`;
  }

  function initSimulator() {
    $$(".sim-tabbar [role=tab]").forEach((button) => {
      button.addEventListener("click", () => renderSimulator(button.dataset.screen));
    });
    renderSimulator("dashboard");
    fetch("../feeds/apps.json", { credentials: "omit" })
      .then((response) => (response.ok ? response.json() : null))
      .then((feed) => {
        const first = feed && Array.isArray(feed.apps) ? feed.apps[0] : null;
        const version = first && Array.isArray(first.versions) && first.versions[0] ? first.versions[0].version : "";
        if (version) {
          simulatorVersion = version;
          if (currentScreen === "dashboard") renderSimulator("dashboard");
        }
      })
      .catch(() => {});
  }

  /* ------------------------------------------------------------------ *
   * Catalog explorer
   * ------------------------------------------------------------------ */

  let catalogs = [];
  let catalogQuery = "";
  let catalogVisible = 24;

  function catalogCategory(source) {
    if (source.category) {
      const label = text(source.category);
      return label.charAt(0).toUpperCase() + label.slice(1);
    }
    const match = text(source.name).match(/(Community|Discovery|Applications|Utilities|Games|Media|Productivity|Developer|Social|News|Photo|Video|Music)/i);
    return match ? match[1] : "Catalog";
  }

  function filteredCatalogs() {
    const query = catalogQuery.trim().toLowerCase();
    if (!query) return catalogs;
    return catalogs.filter((source) => `${source.name} ${source.url} ${catalogCategory(source)}`.toLowerCase().includes(query));
  }

  function renderCatalogs() {
    const grid = $("catalog-grid");
    if (!grid) return;
    const matches = filteredCatalogs();
    const visible = matches.slice(0, catalogVisible);
    $("catalog-count").textContent = `${matches.length} / ${catalogs.length}`;
    if (!visible.length) {
      grid.innerHTML = `<div class="card"><p class="muted">${tr("catalogs_empty")}</p></div>`;
    } else {
      grid.innerHTML = visible.map((source) => {
        const count = Number(source.applicationCount);
        const meta = [];
        meta.push(catalogCategory(source));
        if (Number.isFinite(count) && count > 0) meta.push(`${count} ${tr("catalogs_apps")}`);
        meta.push(source.verified ? tr("catalogs_verified") : tr("catalogs_unverified"));
        return `<article class="catalog-card">
          <div class="catalog-name">${escapeHtml(source.name)}</div>
          <div class="catalog-url" title="${escapeHtml(source.url)}">${escapeHtml(source.url)}</div>
          <div class="catalog-meta">${meta.map((item) => `<span>${escapeHtml(item)}</span>`).join("")}</div>
          <div class="catalog-actions">
            <button class="button small" type="button" data-subscribe="${escapeHtml(source.url)}">${tr("catalogs_subscribe")}</button>
            <button class="button secondary small" type="button" data-qr="${escapeHtml(source.url)}">${tr("catalogs_scan")}</button>
          </div>
        </article>`;
      }).join("");
    }
    $("catalog-more").hidden = visible.length >= matches.length;
  }

  function escapeHtml(value) {
    return text(value).replace(/[&<>"']/g, (character) => ({
      "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
    }[character]));
  }

  function subscribeUrl(url) {
    return `iyanzign://source?url=${encodeURIComponent(url)}`;
  }

  function initCatalogs() {
    $("catalog-search").addEventListener("input", (event) => {
      catalogQuery = event.target.value;
      catalogVisible = 24;
      renderCatalogs();
    });
    $("catalog-more").addEventListener("click", () => {
      catalogVisible += 24;
      renderCatalogs();
    });
    $("catalog-grid").addEventListener("click", (event) => {
      const subscribe = event.target.closest("[data-subscribe]");
      const qr = event.target.closest("[data-qr]");
      if (subscribe) {
        copyText(subscribe.dataset.subscribe);
        window.location.href = subscribeUrl(subscribe.dataset.subscribe);
      }
      if (qr) openQr(qr.dataset.qr, qr.dataset.qr);
    });
    fetch("../feeds/catalogs.json", { credentials: "omit" })
      .then((response) => (response.ok ? response.json() : null))
      .then((feed) => {
        catalogs = feed && Array.isArray(feed.sources) ? feed.sources : [];
        renderCatalogs();
      })
      .catch(() => {
        catalogs = [];
        renderCatalogs();
      });
  }

  /* ------------------------------------------------------------------ *
   * Setup wizard
   * ------------------------------------------------------------------ */

  const INSTALLERS = {
    iyanzign: {
      title: "setup_ours",
      body: "wizard_ours_body",
      link: (url) => `iyanzign://source?url=${encodeURIComponent(url)}`,
    },
    cli: {
      title: "setup_cli",
      body: "wizard_cli_body",
      link: () => "https://iyanmahbub.github.io/IyanZign/website/install.sh",
    },
    manual: {
      title: "setup_manual",
      body: "wizard_manual_body",
      link: (url) => `iyanzign://source?url=${encodeURIComponent(url)}`,
    },
  };
  let installer = "iyanzign";

  function renderWizard() {
    const config = INSTALLERS[installer];
    $("wizard-title").textContent = tr(config.title);
    $("wizard-title").dataset.i18n = config.title;
    $("wizard-body").textContent = tr(config.body);
    $("wizard-body").dataset.i18n = config.body;
    $("wizard-url").textContent = SOURCE_URL;
    $("wizard-open").href = config.link(SOURCE_URL);
    $$("[data-installer]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.installer === installer));
    });
  }

  function initWizard() {
    $$("[data-installer]").forEach((button) => {
      button.addEventListener("click", () => {
        installer = button.dataset.installer;
        renderWizard();
      });
    });
    $("wizard-copy").addEventListener("click", () => copyText(SOURCE_URL));
    $("wizard-qr").addEventListener("click", () => openQr(INSTALLERS[installer].link(SOURCE_URL), SOURCE_URL));
    renderWizard();
  }

  /* ------------------------------------------------------------------ *
   * Local SHA-256 verifier
   * ------------------------------------------------------------------ */

  function expectedDigest() {
    const value = $("verify-expected").value.trim().toLowerCase();
    const match = value.match(/[a-f0-9]{64}/);
    return match ? match[0] : "";
  }

  async function verifyFile(file) {
    const output = $("verify-result");
    if (!file) return;
    output.className = "verify-result";
    output.textContent = `${file.name} · ${formatBytes(file.size)} · ${tr("verify_hashing")}`;
    try {
      const buffer = await file.arrayBuffer();
      const digest = await crypto.subtle.digest("SHA-256", buffer);
      const hex = Array.from(new Uint8Array(digest)).map((byte) => byte.toString(16).padStart(2, "0")).join("");
      const expected = expectedDigest();
      if (!expected) {
        output.className = "verify-result";
        output.textContent = `${file.name} · ${tr("verify_file_label")}: ${hex}. ${tr("verify_invalid")}`;
        return;
      }
      const match = hex === expected;
      output.className = `verify-result ${match ? "match" : "mismatch"}`;
      output.textContent = `${file.name} · ${tr("verify_file_label")}: ${hex} — ${tr(match ? "verify_match" : "verify_mismatch")}`;
    } catch (error) {
      output.className = "verify-result mismatch";
      output.textContent = `${file.name}: ${error.message}`;
    }
  }

  function initVerifier() {
    const drop = $("verify-drop");
    const picker = $("verify-file");
    $("verify-pick").addEventListener("click", () => picker.click());
    picker.addEventListener("change", () => verifyFile(picker.files[0]));
    ["dragenter", "dragover"].forEach((name) => drop.addEventListener(name, (event) => {
      event.preventDefault();
      drop.classList.add("drag");
    }));
    ["dragleave", "drop"].forEach((name) => drop.addEventListener(name, (event) => {
      event.preventDefault();
      drop.classList.remove("drag");
    }));
    drop.addEventListener("drop", (event) => {
      const file = event.dataTransfer && event.dataTransfer.files ? event.dataTransfer.files[0] : null;
      if (file) verifyFile(file);
    });
    $("verify-expected").addEventListener("input", () => {
      const output = $("verify-result");
      if (output.textContent && picker.files[0]) verifyFile(picker.files[0]);
    });
  }

  /* ------------------------------------------------------------------ *
   * QR modal and first-party encoder
   * ------------------------------------------------------------------ */

  function openQr(payload, label) {
    $("qr-title").textContent = tr("qr_title");
    $("qr-subtitle").textContent = label || tr("qr_subtitle");
    const canvas = $("qr-canvas");
    try {
      drawQr(canvas, payload);
    } catch (error) {
      $("qr-subtitle").textContent = error.message;
    }
    $("qr-links").innerHTML = "";
    const link = document.createElement("a");
    link.href = payload;
    link.textContent = payload;
    $("qr-links").appendChild(link);
    if (!$("qr-dialog").open) $("qr-dialog").showModal();
  }

  function drawQr(canvas, payload) {
    const qr = QrCode.encode(payload);
    const quiet = 4;
    const count = qr.size + quiet * 2;
    const scale = Math.max(2, Math.floor(canvas.width / count));
    const actual = count * scale;
    canvas.width = actual;
    canvas.height = actual;
    canvas.style.width = `${actual}px`;
    canvas.style.height = `${actual}px`;
    const context = canvas.getContext("2d");
    context.fillStyle = "#ffffff";
    context.fillRect(0, 0, actual, actual);
    context.fillStyle = "#000000";
    for (let row = 0; row < qr.size; row += 1) {
      for (let col = 0; col < qr.size; col += 1) {
        if (qr.modules[row][col]) context.fillRect((col + quiet) * scale, (row + quiet) * scale, scale, scale);
      }
    }
  }

  const QrCode = (() => {
    const ALIGNMENT = {
      1: [], 2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30],
      6: [6, 34], 7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 46],
    };
    const BLOCKS = {
      1: { ec: 10, groups: [[1, 16]] },
      2: { ec: 16, groups: [[1, 28]] },
      3: { ec: 26, groups: [[1, 44]] },
      4: { ec: 18, groups: [[2, 32]] },
      5: { ec: 24, groups: [[2, 43]] },
      6: { ec: 16, groups: [[4, 27]] },
      7: { ec: 18, groups: [[4, 31]] },
      8: { ec: 22, groups: [[2, 38], [2, 39]] },
      9: { ec: 22, groups: [[3, 36], [2, 37]] },
      10: { ec: 26, groups: [[4, 43], [1, 44]] },
    };
    const EXP = new Array(512);
    const LOG = new Array(256);
    (() => {
      let x = 1;
      for (let i = 0; i < 255; i += 1) {
        EXP[i] = x;
        LOG[x] = i;
        x <<= 1;
        if (x & 0x100) x ^= 0x11d;
      }
      for (let i = 255; i < 512; i += 1) EXP[i] = EXP[i - 255];
    })();
    function multiply(a, b) {
      if (a === 0 || b === 0) return 0;
      return EXP[LOG[a] + LOG[b]];
    }
    const DIVISORS = {};
    function divisorPoly(degree) {
      const result = new Array(degree).fill(0);
      result[degree - 1] = 1;
      let root = 1;
      for (let i = 0; i < degree; i += 1) {
        for (let j = 0; j < degree; j += 1) {
          result[j] = multiply(result[j], root);
          if (j + 1 < degree) result[j] ^= result[j + 1];
        }
        root = multiply(root, 2);
      }
      return result;
    }
    function remainder(data, degree) {
      if (!DIVISORS[degree]) DIVISORS[degree] = divisorPoly(degree);
      const divisor = DIVISORS[degree];
      const result = new Array(degree).fill(0);
      for (const byte of data) {
        const factor = byte ^ result[0];
        result.shift();
        result.push(0);
        for (let i = 0; i < degree; i += 1) result[i] ^= multiply(divisor[i], factor);
      }
      return result;
    }
    function dataCodewords(version) {
      return BLOCKS[version].groups.reduce((sum, group) => sum + group[0] * group[1], 0);
    }
    function chooseVersion(byteLength) {
      for (let version = 1; version <= 10; version += 1) {
        const countBits = version <= 9 ? 8 : 16;
        if (4 + countBits + byteLength * 8 <= dataCodewords(version) * 8) return version;
      }
      throw new Error("QR payload is too large.");
    }
    function encodeData(bytes, version) {
      const capacityBits = dataCodewords(version) * 8;
      const countBits = version <= 9 ? 8 : 16;
      const bits = [];
      const push = (value, length) => {
        for (let i = length - 1; i >= 0; i -= 1) bits.push((value >>> i) & 1);
      };
      push(0x4, 4);
      push(bytes.length, countBits);
      for (const byte of bytes) push(byte, 8);
      const terminator = Math.min(4, capacityBits - bits.length);
      for (let i = 0; i < terminator; i += 1) bits.push(0);
      while (bits.length % 8 !== 0) bits.push(0);
      const data = [];
      for (let i = 0; i < bits.length; i += 8) {
        let value = 0;
        for (let j = 0; j < 8; j += 1) value = (value << 1) | bits[i + j];
        data.push(value);
      }
      const pad = [0xec, 0x11];
      for (let i = 0; data.length < dataCodewords(version); i += 1) data.push(pad[i % 2]);
      return data;
    }
    function interleave(data, version) {
      const block = BLOCKS[version];
      const blocks = [];
      let offset = 0;
      for (const group of block.groups) {
        for (let i = 0; i < group[0]; i += 1) {
          const slice = data.slice(offset, offset + group[1]);
          offset += group[1];
          blocks.push({ data: slice, ecc: remainder(slice, block.ec) });
        }
      }
      const result = [];
      const maxData = Math.max(...blocks.map((item) => item.data.length));
      for (let i = 0; i < maxData; i += 1) {
        for (const item of blocks) if (i < item.data.length) result.push(item.data[i]);
      }
      for (let i = 0; i < block.ec; i += 1) {
        for (const item of blocks) result.push(item.ecc[i]);
      }
      return result;
    }
    function maskBit(mask, row, col) {
      switch (mask) {
        case 0: return (row + col) % 2 === 0;
        case 1: return row % 2 === 0;
        case 2: return col % 3 === 0;
        case 3: return (row + col) % 3 === 0;
        case 4: return (Math.floor(row / 2) + Math.floor(col / 3)) % 2 === 0;
        case 5: return ((row * col) % 2) + ((row * col) % 3) === 0;
        case 6: return (((row * col) % 2) + ((row * col) % 3)) % 2 === 0;
        default: return (((row + col) % 2) + ((row * col) % 3)) % 2 === 0;
      }
    }
    function encode(text) {
      const bytes = Array.from(new TextEncoder().encode(text));
      const version = chooseVersion(bytes.length);
      const size = version * 4 + 17;
      const modules = Array.from({ length: size }, () => new Array(size).fill(false));
      const reserved = Array.from({ length: size }, () => new Array(size).fill(false));
      function setFunction(row, col, dark) {
        modules[row][col] = dark;
        reserved[row][col] = true;
      }
      function finder(row, col) {
        for (let dr = -1; dr <= 7; dr += 1) {
          for (let dc = -1; dc <= 7; dc += 1) {
            const r = row + dr;
            const c = col + dc;
            if (r < 0 || r >= size || c < 0 || c >= size) continue;
            const dark = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6
              && (dr === 0 || dr === 6 || dc === 0 || dc === 6 || (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
            setFunction(r, c, dark);
          }
        }
      }
      finder(0, 0);
      finder(0, size - 7);
      finder(size - 7, 0);
      for (let i = 0; i < size; i += 1) {
        if (!reserved[6][i]) setFunction(6, i, i % 2 === 0);
        if (!reserved[i][6]) setFunction(i, 6, i % 2 === 0);
      }
      const positions = ALIGNMENT[version];
      for (const row of positions) {
        for (const col of positions) {
          if ((row <= 8 && col <= 8) || (row <= 8 && col >= size - 9) || (row >= size - 9 && col <= 8)) continue;
          for (let dr = -2; dr <= 2; dr += 1) {
            for (let dc = -2; dc <= 2; dc += 1) {
              setFunction(row + dr, col + dc, Math.max(Math.abs(dr), Math.abs(dc)) !== 1);
            }
          }
        }
      }
      for (let i = 0; i <= 8; i += 1) {
        reserved[8][i] = true;
        reserved[i][8] = true;
      }
      for (let i = 0; i < 8; i += 1) reserved[8][size - 1 - i] = true;
      for (let i = 0; i < 7; i += 1) reserved[size - 1 - i][8] = true;
      setFunction(size - 8, 8, true);
      if (version >= 7) {
        let rem = version;
        for (let i = 0; i < 12; i += 1) rem = (rem << 1) ^ ((rem >>> 11) * 0x1f25);
        const versionBits = (version << 12) | rem;
        for (let i = 0; i < 18; i += 1) {
          const bit = ((versionBits >>> i) & 1) !== 0;
          const a = size - 11 + (i % 3);
          const b = Math.floor(i / 3);
          setFunction(a, b, bit);
          setFunction(b, a, bit);
        }
      }
      const codewords = interleave(encodeData(bytes, version), version);
      const dataBits = [];
      for (const codeword of codewords) {
        for (let i = 7; i >= 0; i -= 1) dataBits.push((codeword >>> i) & 1);
      }
      let index = 0;
      let upward = true;
      for (let right = size - 1; right >= 1; right -= 2) {
        if (right === 6) right = 5;
        for (let vert = 0; vert < size; vert += 1) {
          for (let j = 0; j < 2; j += 1) {
            const col = right - j;
            const row = upward ? size - 1 - vert : vert;
            if (reserved[row][col]) continue;
            modules[row][col] = index < dataBits.length ? dataBits[index] === 1 : false;
            index += 1;
          }
        }
        upward = !upward;
      }
      function formatBits(mask) {
        const value = mask;
        let rem = value << 10;
        for (let i = 14; i >= 10; i -= 1) {
          if ((rem >>> i) & 1) rem ^= 0x537 << (i - 10);
        }
        return ((value << 10) | rem) ^ 0x5412;
      }
      function applyMask(mask) {
        for (let row = 0; row < size; row += 1) {
          for (let col = 0; col < size; col += 1) {
            if (!reserved[row][col] && maskBit(mask, row, col)) modules[row][col] = !modules[row][col];
          }
        }
        const bits = formatBits(mask);
        const bit = (i) => ((bits >>> i) & 1) !== 0;
        for (let i = 0; i <= 5; i += 1) setFunction(i, 8, bit(i));
        setFunction(7, 8, bit(6));
        setFunction(8, 8, bit(7));
        setFunction(8, 7, bit(8));
        for (let i = 9; i < 15; i += 1) setFunction(8, 14 - i, bit(i));
        for (let i = 0; i < 8; i += 1) setFunction(8, size - 1 - i, bit(i));
        for (let i = 8; i < 15; i += 1) setFunction(size - 15 + i, 8, bit(i));
        setFunction(size - 8, 8, true);
      }
      function penalty() {
        let score = 0;
        for (let row = 0; row < size; row += 1) {
          let runColor = modules[row][0];
          let run = 1;
          for (let col = 1; col < size; col += 1) {
            if (modules[row][col] === runColor) {
              run += 1;
              if (run === 5) score += 3;
              else if (run > 5) score += 1;
            } else {
              runColor = modules[row][col];
              run = 1;
            }
          }
        }
        for (let col = 0; col < size; col += 1) {
          let runColor = modules[0][col];
          let run = 1;
          for (let row = 1; row < size; row += 1) {
            if (modules[row][col] === runColor) {
              run += 1;
              if (run === 5) score += 3;
              else if (run > 5) score += 1;
            } else {
              runColor = modules[row][col];
              run = 1;
            }
          }
        }
        for (let row = 0; row < size - 1; row += 1) {
          for (let col = 0; col < size - 1; col += 1) {
            const color = modules[row][col];
            if (modules[row][col + 1] === color && modules[row + 1][col] === color && modules[row + 1][col + 1] === color) score += 3;
          }
        }
        const patterns = [
          [true, false, true, true, true, false, true, false, false, false, false],
          [false, false, false, false, true, false, true, true, true, false, true],
        ];
        const matches = (line, start, pattern) => pattern.every((value, i) => line[start + i] === value);
        for (let row = 0; row < size; row += 1) {
          for (let col = 0; col + 11 <= size; col += 1) {
            if (patterns.some((pattern) => matches(modules[row], col, pattern))) score += 40;
          }
        }
        for (let col = 0; col < size; col += 1) {
          const line = modules.map((row) => row[col]);
          for (let row = 0; row + 11 <= size; row += 1) {
            if (patterns.some((pattern) => matches(line, row, pattern))) score += 40;
          }
        }
        let dark = 0;
        for (const row of modules) for (const cell of row) if (cell) dark += 1;
        score += Math.floor(Math.abs((dark * 100) / (size * size) - 50) / 5) * 10;
        return score;
      }
      let bestMask = 0;
      let bestPenalty = Infinity;
      for (let mask = 0; mask < 8; mask += 1) {
        applyMask(mask);
        const current = penalty();
        if (current < bestPenalty) {
          bestPenalty = current;
          bestMask = mask;
        }
        applyMask(mask);
      }
      applyMask(bestMask);
      return { size, modules, version, mask: bestMask };
    }
    return { encode };
  })();

  /* ------------------------------------------------------------------ *
   * Search palette
   * ------------------------------------------------------------------ */

  const SECTIONS = [
    ["top", "Overview", "nav_overview"],
    ["install", "Install", "nav_install"],
    ["preview", "Preview", "nav_preview"],
    ["catalogs", "Sources & IPAs", "nav_catalogs"],
    ["compatibility", "Compatibility", "nav_compat"],
    ["changelog", "Changelog", "nav_changelog"],
    ["security", "Security", "nav_security"],
    ["faq", "FAQ", "nav_faq"],
    ["verify", "Verify", "nav_verify"],
  ];

  let paletteResults = [];

  function paletteCommands() {
    const commands = [
      { label: "Copy the on-device install command", kind: tr("palette_actions"), run: () => copyText($("ish-command").textContent) },
      { label: "Copy the one-line installer", kind: tr("palette_actions"), run: () => copyText($("unix-oneline").textContent) },
      { label: "Show the official source QR code", kind: tr("palette_actions"), run: () => openQr(SOURCE_URL, tr("qr_title")) },
      { label: "Switch to OLED Dark", kind: tr("palette_actions"), run: () => { settings.theme = "dark"; saveSettings(); applyTheme(); } },
      { label: "Switch to the Beta channel", kind: tr("palette_actions"), run: () => { settings.channel = "beta"; saveSettings(); applyChannelButtons(); loadChannelRelease(); } },
    ];
    return commands;
  }

  function paletteEntries(query) {
    const needle = query.trim().toLowerCase();
    const entries = [];
    SECTIONS.forEach(([id, fallback, key]) => {
      const label = tr(key) || fallback;
      if (!needle || label.toLowerCase().includes(needle)) {
        entries.push({ label, kind: tr("palette_sections"), href: `#${id}` });
      }
    });
    paletteCommands().forEach((command) => {
      if (!needle || command.label.toLowerCase().includes(needle)) {
        entries.push({ label: command.label, kind: command.kind, run: command.run });
      }
    });
    (Array.isArray(catalogs) ? catalogs : []).forEach((source) => {
      const haystack = `${source.name} ${source.url}`.toLowerCase();
      if (needle && haystack.includes(needle) && entries.length < 40) {
        entries.push({ label: source.name, kind: tr("palette_catalogs"), href: `#catalogs` });
      }
    });
    return entries.slice(0, 40);
  }

  function renderPalette(query) {
    const list = $("palette-results");
    paletteResults = paletteEntries(query);
    if (!paletteResults.length) {
      list.innerHTML = `<li class="palette-empty">${escapeHtml(tr("palette_empty"))}</li>`;
      return;
    }
    list.innerHTML = paletteResults.map((entry, index) => {
      const kind = `<span class="palette-kind">${escapeHtml(entry.kind)}</span>`;
      return entry.href
        ? `<li role="option" aria-selected="false"><a href="${escapeHtml(entry.href)}" data-palette-index="${index}">${escapeHtml(entry.label)}${kind}</a></li>`
        : `<li role="option" aria-selected="false"><button type="button" data-palette-index="${index}">${escapeHtml(entry.label)}${kind}</button></li>`;
    }).join("");
  }

  function runPaletteEntry(entry) {
    if (!entry) return;
    if (entry.href) {
      window.location.hash = entry.href;
    } else if (typeof entry.run === "function") {
      entry.run();
    }
    $("search-palette").close();
  }

  function initPalette() {
    const dialog = $("search-palette");
    const input = $("palette-input");
    if (!dialog || !input) return;
    const open = () => {
      if (!dialog.open) {
        dialog.showModal();
        input.value = "";
        renderPalette("");
        window.setTimeout(() => input.focus(), 30);
      }
    };
    $("open-search").addEventListener("click", open);
    $("palette-close").addEventListener("click", () => dialog.close());
    dialog.addEventListener("click", (event) => {
      if (event.target === dialog) dialog.close();
    });
    input.addEventListener("input", () => renderPalette(input.value));
    input.addEventListener("keydown", (event) => {
      if (event.key === "Enter") {
        runPaletteEntry(paletteResults[0]);
      }
    });
    $("palette-results").addEventListener("click", (event) => {
      const target = event.target.closest("[data-palette-index]");
      if (!target) return;
      runPaletteEntry(paletteResults[Number(target.dataset.paletteIndex)]);
    });
    document.addEventListener("keydown", (event) => {
      const typing = /^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement && document.activeElement.tagName);
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
        event.preventDefault();
        open();
      } else if (event.key === "/" && !typing) {
        event.preventDefault();
        open();
      }
    });
  }

  /* ------------------------------------------------------------------ *
   * Installation hub: three tracks, seven-step wizard, Shortcuts recipes
   * ------------------------------------------------------------------ */

  const HUB_STORE = "iyanzign.portal.hub.v1";

  const TRACKS = ["on-device", "direct", "companion"];
  const STEPS = [
    {
      title: "Choose the track",
      body: "Stay on this device. The on-device track needs no Mac and no Windows box, only a shell that can reach the loopback interface.",
    },
    {
      title: "Install the shell",
      body: "Install a terminal shell from the App Store, open it, and run `apk add -U -q curl` once so the download tool exists.",
    },
    {
      title: "Enable Developer Mode",
      body: "Open Settings › Privacy & Security › Developer Mode and turn it on. The device restarts once.",
    },
    {
      title: "Run the installer",
      body: "Paste the command above. The script downloads the signed package, verifies its SHA-256 digest, and stages it for installation.",
    },
    {
      title: "Authorize the account",
      body: "Enter the Apple ID the package will be signed with. The password goes to the account service and is never written by this site.",
    },
    {
      title: "Trust the app",
      body: "Open Settings › General › VPN & Device Management, select the developer profile, and tap Trust.",
    },
    {
      title: "Done",
      body: "IyanZign appears on the Home screen. Add the launcher shortcut below, and refresh from the app whenever the identity nears expiry.",
    },
  ];
  const SHORTCUTS = {
    launch: [
      "Open Shortcuts and create a new shortcut named IyanZign.",
      "Add the Open App action and select IyanZign.",
      "Add it to the Home screen; the icon launches straight into the signed app.",
    ],
    refresh: [
      "Add the IyanZign Refresh action, then choose All Applications.",
      "Enable Ask Before Running only when you want a confirmation prompt.",
      "Run it manually whenever the app reports an expiry warning.",
    ],
    daily: [
      "Create a personal automation on the Time of Day trigger.",
      "Set the time, enable Repeat Daily, and run immediately without asking.",
      "Add Refresh All so every installed copy renews inside the seven-day window.",
    ],
    jit: [
      "Add the IyanZign Open action and select Just-in-Time activation.",
      "Keep the app open during the handoff; the tunnel stays up until the process exits.",
      "Use a Home screen shortcut when a debugger or memory tool is required.",
    ],
  };

  let hubTrack = "on-device";
  let hubStep = 0;
  let hubMode = "wizard";
  let hubShortcut = "launch";

  function loadHub() {
    try {
      const stored = JSON.parse(localStorage.getItem(HUB_STORE) || "{}");
      if (TRACKS.includes(stored.track)) hubTrack = stored.track;
      if (["wizard", "command"].includes(stored.mode)) hubMode = stored.mode;
      if (Number.isInteger(stored.step) && stored.step >= 0 && stored.step < STEPS.length) hubStep = stored.step;
      if (Object.prototype.hasOwnProperty.call(SHORTCUTS, stored.shortcut)) hubShortcut = stored.shortcut;
    } catch (error) {
      /* A blocked storage area only costs persistence, not function. */
    }
  }

  function saveHub() {
    try {
      localStorage.setItem(HUB_STORE, JSON.stringify({ track: hubTrack, mode: hubMode, step: hubStep, shortcut: hubShortcut }));
    } catch (error) {
      /* Ignore quota and privacy failures. */
    }
  }

  function renderHub() {
    $$("[data-track]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.track === hubTrack));
    });
    TRACKS.forEach((track) => {
      const panel = $(`track-${track}`);
      if (panel) panel.classList.toggle("active", track === hubTrack);
    });
    $$("[data-device-mode]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.deviceMode === hubMode));
    });
    const wizard = $("on-device-wizard");
    const command = $("on-device-command");
    if (wizard) wizard.classList.toggle("active", hubMode === "wizard");
    if (command) command.classList.toggle("active", hubMode === "command");
    $$("[data-step]").forEach((chip) => {
      const index = Number(chip.dataset.step) - 1;
      chip.dataset.state = index < hubStep ? "done" : index === hubStep ? "current" : "todo";
    });
    const body = $("on-device-step-body");
    if (body) {
      const step = STEPS[hubStep];
      body.innerHTML = `<h4 class="step-title">Step ${hubStep + 1} of ${STEPS.length} — ${escapeHtml(step.title)}</h4><p>${escapeHtml(step.body)}</p>`;
    }
    const next = $("on-device-next");
    const back = $("on-device-back");
    if (next) next.textContent = hubStep === STEPS.length - 1 ? "Start over" : "Next step";
    if (back) back.disabled = hubStep === 0;
    $$("[data-shortcut]").forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.shortcut === hubShortcut));
    });
    const recipe = $("shortcut-body");
    if (recipe) {
      recipe.innerHTML = SHORTCUTS[hubShortcut].map((line) => `<li>${escapeHtml(line)}</li>`).join("");
    }
  }

  function initHub() {
    loadHub();
    $$("[data-track]").forEach((button) => {
      button.addEventListener("click", () => {
        hubTrack = button.dataset.track;
        saveHub();
        renderHub();
      });
    });
    $$("[data-device-mode]").forEach((button) => {
      button.addEventListener("click", () => {
        hubMode = button.dataset.deviceMode;
        saveHub();
        renderHub();
      });
    });
    const next = $("on-device-next");
    const back = $("on-device-back");
    if (next) {
      next.addEventListener("click", () => {
        hubStep = hubStep === STEPS.length - 1 ? 0 : hubStep + 1;
        saveHub();
        renderHub();
      });
    }
    if (back) {
      back.addEventListener("click", () => {
        hubStep = Math.max(0, hubStep - 1);
        saveHub();
        renderHub();
      });
    }
    $$("[data-shortcut]").forEach((button) => {
      button.addEventListener("click", () => {
        hubShortcut = button.dataset.shortcut;
        saveHub();
        renderHub();
      });
    });
    ["copy-ish:ish-command", "copy-oneline:unix-oneline", "copy-companion:companion-command"].forEach((pair) => {
      const [buttonId, codeId] = pair.split(":");
      const trigger = $(buttonId);
      const code = $(codeId);
      if (trigger && code) trigger.addEventListener("click", () => copyText(code.textContent));
    });
    const consent = $("direct-consent");
    const install = $("direct-install");
    if (consent && install) {
      consent.addEventListener("change", () => {
        if (consent.checked) {
          install.removeAttribute("aria-disabled");
          install.classList.remove("disabled");
          install.href = "iyanzign://install";
          toast(tr("toast_consent"));
        } else {
          install.setAttribute("aria-disabled", "true");
          install.classList.add("disabled");
          install.href = "#";
        }
      });
    }
    const handoff = $("companion-qr");
    if (handoff) {
      handoff.addEventListener("click", () => openQr(SOURCE_URL, tr("qr_title")));
    }
    renderHub();
  }

  /* ------------------------------------------------------------------ *
   * Release timeline
   * ------------------------------------------------------------------ */

  function formatTimelineDate(value) {
    if (!value) return "";
    const parsed = new Date(value);
    if (Number.isNaN(parsed.getTime())) return text(value);
    return parsed.toLocaleDateString(document.documentElement.lang || "en", { year: "numeric", month: "short", day: "numeric" });
  }

  function renderTimeline(releases, channel) {
    const list = $("changelog-timeline");
    if (!list) return;
    const entries = Array.isArray(releases) ? releases : [];
    const visible = channel === "stable"
      ? entries.filter((release) => (release.channel || "stable") === "stable")
      : entries.filter((release) => ["stable", "beta", "rc"].includes(release.channel || "stable"));
    if (!visible.length) {
      list.innerHTML = `<li><p>${escapeHtml(tr("changelog_empty"))}</p></li>`;
      return;
    }
    list.innerHTML = visible.slice(0, 8).map((release) => {
      const version = text(release.tag_name || release.version || release.name);
      const label = text(release.channel || "stable");
      const date = formatTimelineDate(release.published_at || release.created_at || release.date);
      const summary = text(release.body || release.notes || "").split("\n").filter(Boolean).slice(0, 2).join(" ");
      return `<li>
        <h3>${escapeHtml(version)} <span class="status-pill">${escapeHtml(label)}</span></h3>
        <time datetime="${escapeHtml(text(release.published_at || release.date))}">${escapeHtml(date)}</time>
        ${summary ? `<p>${escapeHtml(summary)}</p>` : ""}
      </li>`;
    }).join("");
  }

  /* ------------------------------------------------------------------ *
   * Offline shell
   * ------------------------------------------------------------------ */

  function initOffline() {
    if (!("serviceWorker" in navigator)) {
      $("sw-status").textContent = "Service workers are unavailable in this browser.";
      return;
    }
    const secure = window.isSecureContext || ["localhost", "127.0.0.1"].includes(window.location.hostname);
    if (!secure) {
      $("sw-status").textContent = tr("settings_cache_unknown");
      return;
    }
    navigator.serviceWorker.register("sw.js").then((registration) => {
      $("sw-status").textContent = registration.active ? "Offline cache is ready." : "Offline cache is installing.";
    }).catch(() => {
      $("sw-status").textContent = tr("settings_cache_unknown");
    });
    window.addEventListener("online", () => loadChannelRelease());
    window.addEventListener("offline", () => setStatusPill("offline", "status_offline"));
  }

  function bootPortal() {
    initSettings();
    initSimulator();
    initCatalogs();
    initHub();
    initPalette();
    initWizard();
    initVerifier();
    initOffline();
    $("qr-close").addEventListener("click", () => $("qr-dialog").close());
    loadChannelRelease();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", bootPortal);
  } else {
    bootPortal();
  }
})();