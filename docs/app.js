"use strict";
(() => {
  const picker = document.querySelector("#language");
  const supported = [...picker.options].map(option => option.value);
  const error = document.querySelector("#language-status span");
  const guide = document.querySelector('[data-i18n="readGuide"]');
  const englishGuide = guide.href;
  const fields = [
    ...Array.from(document.querySelectorAll("[data-i18n]"), node => [node, node.dataset.i18n]),
    ...Array.from(document.querySelectorAll("[data-i18n-aria]"), node => [node, node.dataset.i18nAria, "aria-label"]),
    ...Array.from(document.querySelectorAll("[data-i18n-alt]"), node => [node, node.dataset.i18nAlt, "alt"]),
    [document.querySelector("title"), "title"],
    [document.querySelector('meta[property="og:title"]'), "title", "content"],
    [document.querySelector('meta[name="description"]'), "description", "content"],
    [document.querySelector('meta[property="og:description"]'), "description", "content"]
  ];
  // English already ships in the HTML and remains available offline.
  const english = Object.fromEntries(fields.map(([node, key, attribute]) =>
    [key, attribute ? node.getAttribute(attribute) : node.textContent]));
  let request = 0;
  let current = "en";

  function resolveLanguage(value) {
    if (typeof value !== "string") return;
    let locale;
    try { locale = new Intl.Locale(value.replaceAll("_", "-")); } catch { return; }
    if (locale.language === "zh") {
      if (locale.script) return locale.script === "Hant" ? "zh-Hant" : "zh-Hans";
      return ["TW", "HK", "MO"].includes(locale.region) ? "zh-Hant" : "zh-Hans";
    }
    if (locale.language === "pt") return "pt-BR";
    if (supported.includes(locale.language)) return locale.language;
  }

  async function loadMessages(language) {
    if (language === "en") return english;
    const response = await fetch("./locales/" + language + ".json", { cache: "no-cache" });
    if (!response.ok) throw new Error("Language unavailable");
    const messages = await response.json();
    // Reject incomplete or outdated catalogs before changing any visible text.
    if (!Object.keys(english).every(key => typeof messages?.[key] === "string" && messages[key].trim())) {
      throw new Error("Incomplete translation");
    }
    return messages;
  }

  async function changeLanguage(language, remember = false) {
    const generation = ++request;
    picker.setAttribute("aria-busy", "true");
    error.hidden = true;
    let messages;
    try {
      messages = await loadMessages(language);
    } catch {
      if (generation !== request) return;
      picker.value = current;
      document.documentElement.dataset.localeReady = current;
      error.hidden = false;
      return;
    } finally {
      if (generation === request) picker.removeAttribute("aria-busy");
    }
    if (generation !== request) return;
    for (const [node, key, attribute] of fields) {
      if (attribute) node.setAttribute(attribute, messages[key]);
      else node.textContent = messages[key];
    }
    current = language;
    document.documentElement.lang = language;
    document.documentElement.dir = language === "ar" ? "rtl" : "ltr";
    const locale = new Intl.Locale(language).maximize();
    document.querySelector('meta[property="og:locale"]').content = locale.language + "_" + locale.region;
    picker.value = language;
    const chinese = language.startsWith("zh");
    guide.href = chinese ? "https://github.com/imboni/usb-volume/blob/main/README.zh-CN.md" : englishGuide;
    guide.hreflang = chinese ? "zh-Hans" : "en";
    const screenshotLanguage = chinese ? "zh" : "en";
    const nativeScreenshotLanguage = language === "ar" ? "ar" : screenshotLanguage;
    document.querySelector("#hero-screenshot").src = "./assets/mixer-light-" + nativeScreenshotLanguage + ".png";
    document.querySelector("#dark-screenshot").src = "./assets/mixer-dark-" + nativeScreenshotLanguage + ".png";
    document.querySelector("#browser-screenshot").src = "./assets/browser-light-" + screenshotLanguage + ".png";
    document.documentElement.dataset.localeReady = language;
    if (remember) {
      try { localStorage.setItem("usb-volume-language", language); } catch {}
      const url = new URL(location.href);
      url.searchParams.set("lang", language);
      try { history.replaceState(null, "", url); } catch {}
    }
  }

  let stored;
  try { stored = localStorage.getItem("usb-volume-language"); } catch {}
  const requested = new URL(location.href).searchParams.get("lang");
  const preferred = resolveLanguage(requested) || resolveLanguage(stored) || (navigator.languages || [navigator.language]).map(resolveLanguage).find(Boolean) || "en";
  picker.addEventListener("change", () => changeLanguage(picker.value, true));
  picker.closest("label").hidden = false;
  document.addEventListener("keydown", () => { document.documentElement.dataset.input = "keyboard"; }, { passive: true });
  document.addEventListener("pointerdown", () => { document.documentElement.dataset.input = "pointer"; }, { passive: true });
  changeLanguage(preferred);
})();
