const REPO = "SUNGMYEONGGI/notchy";
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (id) => document.getElementById(id);

const MODULES = [
  { id: "home", title: "Home", hue: "#9aa0b2", img: "home", desc: "Summary cards for music, timer, calendar, tasks, system stats, usage, and life. Click a card title to open its tab." },
  { id: "media", title: "Media", hue: "#54e085", img: "media", desc: "Spotify track metadata, progress bar, playback controls, and optional album artwork." },
  { id: "files", title: "Files", hue: "#66b3ff", img: "files", desc: "Bookmark-based file shelf with PDF merge/split/rotate, image conversion, resizing, and Vision OCR." },
  { id: "clipboard", title: "Clipboard", hue: "#fab35c", img: "clipboard", desc: "Searchable text history that skips password-manager items and excluded apps, with snippets and retention rules." },
  { id: "timer", title: "Timer", hue: "#ff805c", img: "timer", desc: "Countdown and Pomodoro timers using monotonic-clock drift correction. Focus time logs to Usage." },
  { id: "calendar", title: "Calendar", hue: "#ff7078", img: "calendar", desc: "Today's EventKit schedule and meeting links, with system alerts even when the notch is hidden." },
  { id: "tasks", title: "Tasks", hue: "#5cd6d1", img: "tasks", desc: "Local checklists, D-day countdowns, and optional Apple Reminders sync with IME composition support." },
  { id: "system", title: "System", hue: "#9edb66", img: "system", desc: "Battery, CPU, memory, network throughput, and Keep Awake controls." },
  { id: "workspace", title: "Workspace", hue: "#8f9eff", img: "workspace", desc: "Open app, folder, file, and URL bundles together. Optional Accessibility access restores window frames." },
  { id: "launcher", title: "Launcher", hue: "#8f9eff", img: "launcher", desc: "Search apps, profiles, shortcuts, and scripts by substring or Hangul initial consonant (chosung)." },
  { id: "developer", title: "Developer", hue: "#5cccf5", img: "developer", desc: "Read-only Git status, local port viewer with kill confirmation, terminal/SSH shortcuts, and local Docker status." },
  { id: "research", title: "Research", hue: "#ed94e6", img: "research", desc: "Time-zone and AoE conference deadlines, folder and Zotero links, and BibTeX or CSL JSON paper lists." },
  { id: "latex", title: "LaTeX", hue: "#ed94e6", img: "latex", desc: "Cache builds with -norc and -no-shell-escape, plus parsed error, warning, and typesetting logs." },
  { id: "usage", title: "Usage", hue: "#f59e6b", img: "usage", desc: "Active app Bundle IDs, idle time, focus time, and completed tasks without keystrokes. Exports to CSV." },
  { id: "life", title: "Life", hue: "#ff8fb3", img: "life", desc: "Weekly habits, manual spending and budget logs, subscription reminders, and EMOM/AMRAP/interval timers." },
  { id: "automation", title: "Automation", hue: "#e6cc75", img: "automation", desc: "Schedule, app, folder, and device-event rules with a kill switch, cooldowns, dry-run, confirm prompts, and auto-pause." },
];

// ---------- theme toggle ----------
const root = document.documentElement;
const savedTheme = localStorage.getItem("notchy-theme");
if (savedTheme === "light" || savedTheme === "dark") root.dataset.theme = savedTheme;
$("theme-toggle")?.addEventListener("click", () => {
  const isDark = root.dataset.theme
    ? root.dataset.theme === "dark"
    : matchMedia("(prefers-color-scheme: dark)").matches;
  const next = isDark ? "light" : "dark";
  root.dataset.theme = next;
  localStorage.setItem("notchy-theme", next);
});

// ---------- cast pills (hero & footer) ----------
const cast = $("cast");
if (cast) {
  cast.innerHTML = MODULES.map(
    (m) => `<button type="button" data-open-mod="${m.id}" style="--hue:${m.hue}"><i></i>${m.title}</button>`
  ).join("");
}
const cast2 = $("cast2");
if (cast2) {
  cast2.innerHTML = MODULES.slice(0, 12).map((m) => `<span style="--hue:${m.hue}" title="${m.title}"></span>`).join("");
}
const hubDots = $("hub-dots");
if (hubDots) {
  hubDots.innerHTML = MODULES.slice(0, 12).map((m) => `<i style="--hue:${m.hue}"></i>`).join("");
}

// ---------- live menu bar clocks ----------
function updateClocks() {
  const text = new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", hour12: true });
  for (const id of ["menu-clock", "inst-clock"]) {
    const el = $(id);
    if (el) el.textContent = text;
  }
}
updateClocks();
setInterval(updateClocks, 15000);

// ---------- interactive MacBook notch demo ----------
const desktop = $("desktop");
const notchImg = $("notch-screen");
const caption = $("demo-caption");
const tabBar = $("mod-tabs");
const toggleBtn = $("toggle-notch");
const autoBtn = $("auto-play");
let currentMod = 0;
let isOpen = true;
let autoTimer = null;

if (tabBar) {
  tabBar.innerHTML = MODULES.map(
    (m, i) => `<button type="button" role="tab" data-idx="${i}" aria-selected="${i === 0}" style="--hue:${m.hue}"><i></i>${m.title}</button>`
  ).join("");
}

function setOpen(next) {
  isOpen = next;
  if (desktop) desktop.dataset.open = String(next);
  if (toggleBtn) toggleBtn.textContent = next ? "Collapse" : "Expand";
}

function showModule(index, { scroll = false } = {}) {
  currentMod = (index + MODULES.length) % MODULES.length;
  const mod = MODULES[currentMod];
  setOpen(true);
  if (notchImg) {
    notchImg.src = `screens/${mod.img}.webp`;
    notchImg.alt = `MyNotch ${mod.title} module screenshot`;
  }
  if (caption) caption.innerHTML = `<b>${mod.title}:</b> ${mod.desc}`;
  tabBar?.querySelectorAll("button").forEach((btn, i) => {
    btn.setAttribute("aria-selected", String(i === currentMod));
  });
  if (scroll) $("demo")?.scrollIntoView({ behavior: reducedMotion ? "auto" : "smooth", block: "center" });
}

function stopAuto() {
  clearInterval(autoTimer);
  autoTimer = null;
  if (autoBtn) autoBtn.setAttribute("aria-pressed", "false");
}

function startAuto() {
  stopAuto();
  if (reducedMotion) return;
  autoTimer = setInterval(() => showModule(currentMod + 1), 3200);
  if (autoBtn) autoBtn.setAttribute("aria-pressed", "true");
}

showModule(0);

tabBar?.addEventListener("click", (e) => {
  const btn = e.target.closest("button[data-idx]");
  if (!btn) return;
  stopAuto();
  showModule(Number(btn.dataset.idx));
});

cast?.addEventListener("click", (e) => {
  const btn = e.target.closest("button[data-open-mod]");
  if (!btn) return;
  const idx = MODULES.findIndex((m) => m.id === btn.dataset.openMod);
  if (idx >= 0) {
    stopAuto();
    showModule(idx, { scroll: true });
  }
});

$("notch-compact")?.addEventListener("click", () => { stopAuto(); setOpen(true); });
toggleBtn?.addEventListener("click", () => { stopAuto(); setOpen(!isOpen); });
autoBtn?.addEventListener("click", () => (autoTimer ? stopAuto() : startAuto()));

// ---------- marquee ----------
const ITEMS = [
  "SwiftUI", "AppKit NSPanel", "Spotify AppleScript", "EventKit Calendar", "Apple Reminders",
  "PDFKit", "Vision OCR", "CoreAudio", "Read-only Git", "Local Docker Socket",
  "Zotero BibTeX / CSL", "LaTeX Log Parser", "Carbon Global Hotkeys", "Accessibility Layouts",
  "JSONStore 0600", "ProcessRunner", "Redactor Masking",
];
const marquee = $("marquee");
if (marquee) {
  const row = ITEMS.map((t) => `<span><b></b>${t}</span>`).join("");
  marquee.innerHTML = `<div class="track">${row}</div><div class="track" aria-hidden="true">${row}</div>`;
}

// ---------- SVG bezier beams ----------
const beams = $("beams");
const beamSvg = beams?.querySelector(".beam-svg");
function drawBeams() {
  if (!beams || !beamSvg) return;
  const base = beams.getBoundingClientRect();
  const rect = (el) => {
    const r = el.getBoundingClientRect();
    return { l: r.left - base.left, r: r.right - base.left, cx: r.left - base.left + r.width / 2, cy: r.top - base.top + r.height / 2, t: r.top - base.top, b: r.bottom - base.top };
  };
  let html = "";
  let n = 0;
  for (const target of beams.querySelectorAll("[data-from]")) {
    for (const id of target.dataset.from.split(" ")) {
      const src = beams.querySelector(`[data-id="${id}"]`);
      if (!src) continue;
      const a = rect(src);
      const b = rect(target);
      const d = a.r < b.l
        ? `M${a.r},${a.cy} C${(a.r + b.l) / 2},${a.cy} ${(a.r + b.l) / 2},${b.cy} ${b.l},${b.cy}`
        : `M${a.cx},${a.b} C${a.cx},${(a.b + b.t) / 2} ${b.cx},${(a.b + b.t) / 2} ${b.cx},${b.t}`;
      html += `<path class="base" d="${d}"/><path class="flow" d="${d}" pathLength="100" style="animation-delay:-${((n++ * 0.52) % 3.4).toFixed(2)}s"/>`;
    }
  }
  beamSvg.innerHTML = html;
}
if (beams) {
  new ResizeObserver(drawBeams).observe(beams);
  document.fonts?.ready.then(drawBeams);
}

// ---------- animated local safety log ----------
const EVENTS = [
  ["#8f9eff", "ContextSwitcher: Xcode → Developer tab", "Switched", "safe"],
  ["#5cccf5", "GitClient: core.fsmonitor=false", "Read-only", "ok"],
  ["#fab35c", "Clipboard: password manager blocked", "Excluded", "safe"],
  ["#e6cc75", "Automation: PDF cleanup rule dry-run", "Dry-run", "ok"],
  ["#e6cc75", "ScriptLibrary: chmod go-w check passed", "Allowed", "ok"],
  ["#e6cc75", "Automation: temp-file cleanup script", "Confirm", "wait"],
  ["#e6cc75", "Redactor: token=••• masked", "Redacted", "safe"],
  ["#66b3ff", "JSONStore: notes.json (0600 atomic swap)", "Saved", "ok"],
  ["#9edb66", "Soak: CPU 0.06% · RSS 63MB", "Stable", "ok"],
  ["#ed94e6", "TexBuilder: -no-shell-escape build", "Isolated", "safe"],
];
const log = $("log");
if (log) {
  let idx = 0;
  let sec = 9 * 3600 + 12 * 60;
  const push = () => {
    const [hue, text, label, cls] = EVENTS[idx++ % EVENTS.length];
    sec += 3 + (idx % 5) * 4;
    const ts = [sec / 3600, (sec / 60) % 60, sec % 60].map((v) => String(Math.floor(v)).padStart(2, "0")).join(":");
    const li = document.createElement("li");
    li.innerHTML = `<time>${ts}</time><i class="ldot" style="--hue:${hue}"></i><code>${text}</code><span class="tag ${cls}">${label}</span>`;
    log.append(li);
    while (log.children.length > 8) log.firstElementChild.remove();
  };
  for (let i = 0; i < 6; i++) push();
  if (!reducedMotion) setInterval(push, 1900);
}

// ---------- install steps ----------
const screen = $("screen");
const stepsEl = $("steps");
const instCap = $("inst-caption");
const STEP_CAPTIONS = [
  "Clone the repo and add your Apple Development team ID to Config/Local.xcconfig.",
  "Run Scripts/install.sh to build Release, verify signatures, and install into /Applications.",
  "Turn on Launch at Login from the menu bar and grant permissions as you use each feature.",
  "Hover over the notch or press your global shortcut to reveal all 16 modules.",
];
if (screen && stepsEl && instCap) {
  const btns = [...stepsEl.querySelectorAll("button[data-step]")];
  const cursor = screen.querySelector(".cursor");
  let step = 1;
  let timer = null;
  let touched = false;

  const setStep = (next) => {
    step = next;
    screen.dataset.step = String(next);
    btns.forEach((b) => Number(b.dataset.step) === next ? b.setAttribute("aria-current", "step") : b.removeAttribute("aria-current"));
    instCap.innerHTML = `<span>${next}</span><em>${STEP_CAPTIONS[next - 1]}</em>`;
    const target = screen.querySelector(`.s${next} .target`);
    if (target && cursor) {
      const sr = screen.getBoundingClientRect();
      const tr = target.getBoundingClientRect();
      cursor.style.left = `${tr.left - sr.left + tr.width * 0.65}px`;
      cursor.style.top = `${tr.top - sr.top + tr.height * 0.55}px`;
    }
  };

  btns.forEach((b) => b.addEventListener("click", () => {
    touched = true;
    clearInterval(timer);
    setStep(Number(b.dataset.step));
  }));
  requestAnimationFrame(() => setStep(1));
  addEventListener("resize", () => setStep(step));
  if (!reducedMotion) {
    new IntersectionObserver(([entry]) => {
      clearInterval(timer);
      if (entry.isIntersecting && !touched) timer = setInterval(() => setStep((step % btns.length) + 1), 3600);
    }, { threshold: 0.35 }).observe(screen);
  }
}

// ---------- copy buttons ----------
for (const btn of document.querySelectorAll(".copy")) {
  btn.addEventListener("click", async () => {
    const text = btn.previousElementSibling?.textContent?.trim() ?? "";
    try {
      await navigator.clipboard.writeText(text);
      btn.textContent = "Copied";
    } catch {
      btn.textContent = "Press ⌘C";
      getSelection()?.selectAllChildren(btn.previousElementSibling);
    }
    setTimeout(() => (btn.textContent = "Copy"), 1600);
  });
}

// ---------- latest release / tag info ----------
fetch(`https://api.github.com/repos/${REPO}/tags?per_page=1`)
  .then((r) => (r.ok ? r.json() : null))
  .then((tags) => {
    const el = $("release");
    const tag = Array.isArray(tags) ? tags[0] : null;
    if (!el || !tag?.name) return;
    const strong = document.createElement("strong");
    strong.textContent = tag.name;
    const link = document.createElement("a");
    link.href = `https://github.com/${REPO}/tree/${encodeURIComponent(tag.name)}`;
    link.textContent = "View release source";
    el.replaceChildren(
      document.createTextNode("Latest tag "),
      strong,
      document.createTextNode(" · Apple Silicon MacBook (notch) · macOS 27+ · "),
      link
    );
  })
  .catch(() => {});
