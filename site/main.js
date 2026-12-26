const REPO = "SUNGMYEONGGI/notchy";
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (id) => document.getElementById(id);

const smooth = reducedMotion ? "auto" : "smooth";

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

const press = (buttons, active) => buttons.forEach((b) => b.setAttribute("aria-pressed", String(b === active)));

// ---------- the character ----------
const CLOSED_EYE = '<svg viewBox="0 0 37 26" aria-hidden="true"><path d="M6 19C9 5 28 5 31 19" fill="none" stroke="#fff" stroke-width="8" stroke-linecap="round"/></svg>';
const drawEyes = (el) => { el.innerHTML = `<i></i><i></i>${CLOSED_EYE}${CLOSED_EYE}`; };
document.querySelectorAll(".eyes").forEach(drawEyes);

/** Looks at a point on the page, the same way the app does while you drag a file. */
function lookAt(x, y) {
  for (const el of document.querySelectorAll(".eyes[data-follow]")) {
    const r = el.getBoundingClientRect();
    if (!r.width || r.bottom < 0 || r.top > innerHeight) continue;
    const dx = x - (r.left + r.width / 2), dy = y - (r.top + r.height / 2), d = Math.max(Math.hypot(dx, dy), 60);
    el.style.setProperty("--gx", (dx / d).toFixed(2));
    el.style.setProperty("--gy", (dy / d).toFixed(2));
  }
}
if (!reducedMotion) {
  let queued = false;
  addEventListener("pointermove", (e) => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => { queued = false; lookAt(e.clientX, e.clientY); });
  }, { passive: true });
}

const MOOD_TEXT = {
  open: "The notch is the body, so the app only draws two eyes. They blink every few seconds and follow the file you drag.",
  wide: "Something needs you: a meeting is about to start, or a file is on its way.",
  focus: "A focus session is running. It narrows its eyes and leaves you alone.",
  happy: "The timer ran out, the build passed, or the files are converted.",
  sleep: "You are on a break, and so is the notch.",
  worried: "A script failed or a permission is missing. The message next to the eyes says which.",
};
const moodButtons = [...$("moods").children];
function setMood(button) {
  press(moodButtons, button);
  $("face-eyes").dataset.mood = button.dataset.mood;
  $("face-text").textContent = MOOD_TEXT[button.dataset.mood] + (button.dataset.mood === "open" ? " Turn it off in Settings if you prefer plain icons." : "");
}
moodButtons.forEach((b) => b.addEventListener("click", () => setMood(b)));
setMood(moodButtons[0]);

// ---------- live menu bar clocks ----------
function updateClocks() {
  const text = new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", hour12: true });
  document.querySelectorAll(".clock, #inst-clock").forEach((el) => { el.textContent = text; });
}
updateClocks();
setInterval(updateClocks, 15000);

// ---------- live notch ----------
const LYRICS = ["City lights fading into quiet blue", "Midnight signal calling back to you", "Hold the rhythm till the morning breaks"];
const eyes = (mood) => `<span class="eyes" data-mood="${mood}"><i></i><i></i>${CLOSED_EYE}${CLOSED_EYE}</span>`;
const clockText = (s) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
let tick = 0;
/** left, right: what each side shows and how wide it is, in % of the screen. shot: the panel that opens on hover. */
const STATES = {
  music: { left: () => `<span class="cover"></span><span class="grow">${LYRICS[Math.floor(tick / 3) % 3]}</span>`, right: () => '<span class="eq"><i></i><i></i><i></i><i></i></span>', size: [25, 5], shot: "media",
    text: "The closed notch shows the cover and the line being sung. Hover over it to open the player." },
  volume: { left: () => '<svg class="ic"><use href="#i-volume-2"/></svg>' + `<span class="meter"><i style="width:${volume()}%"></i></span>`, right: () => `<b>${volume()}%</b>`, size: [15, 6], shot: "sound",
    text: "Change the volume with your own shortcut and the level appears here, then goes away." },
  timer: { left: () => eyes("focus"), right: () => `<b>${clockText(1499 - tick)}</b>`, size: [6, 7], shot: "timer",
    text: "Focus time counts down beside the camera. Hover to pause it or skip to the break." },
  done: { left: () => `${eyes("happy")}<span class="grow">Tests passed in 4m 12s</span>`, right: () => "", size: [20, 0], shot: "developer",
    text: "A finished timer, build, or download gets one short line. Nothing covers your work." },
};
const volume = () => [38, 44, 50, 56, 62, 62][tick % 6];
const live = $("live"), notch = $("notch"), panelImg = $("panel-img"), file = $("file"), stage = $("stage");
const stateButtons = [...$("states").children];
let state = "music", rotates = !reducedMotion;

const SHOT_TITLE = { media: "Media", sound: "Sound", timer: "Timer", developer: "Developer", files: "Files", home: "Home" };
function openPanel(shot) {
  live.dataset.open = shot;
  notch.setAttribute("aria-expanded", "true");
  if (shot === "drop") return;
  panelImg.src = `screens/${shot}.webp`;
  panelImg.alt = `MyNotch ${SHOT_TITLE[shot]} screen`;
}
function closePanel() {
  delete live.dataset.open;
  notch.setAttribute("aria-expanded", "false");
}
function drawNotch() {
  const s = STATES[state];
  if (!s) return;
  const [left, right] = [notch.querySelector(".left"), notch.querySelector(".right")];
  // Redraw only what changed, so blinking eyes and bars do not restart every second.
  for (const [el, html, size] of [[left, s.left(), s.size[0]], [right, s.right(), s.size[1]]]) {
    if (el.dataset.html !== html) { el.dataset.html = html; el.innerHTML = html; }
    el.style.width = size ? `max(${size}cqw, ${size * 5.2}px)` : "0";
  }
}
function setState(next, byUser = false) {
  if (byUser) rotates = false;
  state = next;
  tick = 0;
  press(stateButtons, stateButtons.find((b) => b.dataset.state === next));
  closePanel();
  if (next === "open") {
    openPanel("home");
    $("demo-caption").textContent = "Seventeen modules behind one tab bar. Click empty space to pin the panel, press Esc to close it.";
  } else if (next === "drop") {
    $("demo-caption").textContent = "Drag Q4-Report.pdf from the desktop onto the notch.";
    if (byUser) sendFile();
  } else {
    drawNotch();
    $("demo-caption").textContent = STATES[next].text;
  }
}
stateButtons.forEach((b) => b.addEventListener("click", () => setState(b.dataset.state, true)));
notch.addEventListener("pointerenter", (e) => { if (e.pointerType === "mouse" && STATES[state] && !drag) { rotates = false; openPanel(STATES[state].shot); } });
notch.addEventListener("click", () => { rotates = false; openPanel(STATES[state]?.shot ?? "home"); });
$("panel").addEventListener("pointerleave", (e) => { if (e.pointerType === "mouse" && STATES[state] && !drag) closePanel(); });
stage.addEventListener("click", (e) => { if (e.target === stage && live.dataset.open) closePanel(); });
addEventListener("keydown", (e) => { if (e.key === "Escape" && live.dataset.open) closePanel(); });

let stageVisible = false;
new IntersectionObserver(([entry]) => { stageVisible = entry.isIntersecting; }).observe(stage);
const ORDER = ["music", "volume", "timer", "done"];
if (!reducedMotion) setInterval(() => {
  if (!stageVisible || document.hidden || live.dataset.open) return;
  tick += 1;
  if (rotates && tick >= 7) setState(ORDER[(ORDER.indexOf(state) + 1) % ORDER.length]);
  else drawNotch();
}, 1000);

// ---------- drag a file onto the notch ----------
let drag = null;
const moveFile = (x, y) => { file.style.transform = `translate(${x}px, ${y}px)`; };
function dropped() {
  openPanel("files");
  $("demo-caption").textContent = "Files keeps a bookmark, so the original stays where it was. Drag it back out, merge it, or send it on.";
  file.style.opacity = "0";
  setTimeout(() => { file.style.transform = ""; file.style.opacity = ""; }, 900);
}
file.addEventListener("pointerdown", (e) => {
  rotates = false;
  drag = { x: e.clientX, y: e.clientY, moved: false };
  file.setPointerCapture(e.pointerId);
});
file.addEventListener("pointermove", (e) => {
  if (!drag) return;
  const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
  if (!drag.moved && Math.hypot(dx, dy) < 4) return;
  if (!drag.moved) { drag.moved = true; setState("drop"); file.dataset.dragging = ""; }
  moveFile(dx, dy);
  const r = stage.getBoundingClientRect();
  const isNear = e.clientY - r.top < r.height * 0.45 && Math.abs(e.clientX - (r.left + r.width / 2)) < r.width * 0.4;
  if (isNear !== (live.dataset.open === "drop")) isNear ? openPanel("drop") : closePanel();
});
const endDrag = (cancelled) => {
  if (!drag) return;
  const { moved } = drag;
  drag = null;
  delete file.dataset.dragging;
  if (!moved) return;
  if (!cancelled && live.dataset.open === "drop") return dropped();
  closePanel();
  file.style.transform = "";
};
file.addEventListener("pointerup", () => { const wasClick = drag && !drag.moved; endDrag(false); if (wasClick) setState("drop", true); });
file.addEventListener("pointercancel", () => endDrag(true));
file.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); setState("drop", true); } });

/** Plays the drag for people who press the button instead. */
function sendFile() {
  const r = stage.getBoundingClientRect(), f = file.getBoundingClientRect();
  const x = r.left + r.width / 2 - (f.left + f.width / 2), y = r.top + r.height * 0.3 - (f.top + f.height / 2);
  openPanel("drop");
  if (reducedMotion) return dropped();
  file.animate([{ transform: "none" }, { transform: `translate(${x}px, ${y}px)` }], { duration: 1100, easing: "cubic-bezier(.4,0,.2,1)" }).finished
    .then(() => { if (state === "drop") dropped(); }).catch(() => {});
  const start = performance.now();
  const follow = (now) => {
    const f = file.getBoundingClientRect();
    lookAt(f.left + f.width / 2, f.top + f.height / 2);
    if (now - start < 1100) requestAnimationFrame(follow);
  };
  requestAnimationFrame(follow);
}
setState("music");

// ---------- tour: one screen per module in the list below ----------
const tour = $("tour"), dock = $("dock");
const SHOTS = [...document.querySelectorAll("#mods button")].map((b) => ({
  id: b.dataset.module, shot: b.dataset.shot, hue: b.style.getPropertyValue("--hue"),
  title: b.querySelector("b").textContent, desc: b.querySelector(".desc").textContent, icon: b.querySelector(".tile").innerHTML,
}));
tour.style.setProperty("--steps", SHOTS.length);
dock.innerHTML = SHOTS.map((s) => `<button type="button" data-goto="${s.id}" aria-pressed="false" aria-label="${s.title}" title="${s.title}" style="--hue:${s.hue}">${s.icon}</button>`).join("");
const dockButtons = [...dock.children];
let step = -1;
function showStep(next) {
  if (next === step) return;
  step = next;
  const s = SHOTS[step];
  const img = Object.assign(new Image(1440, 664), { src: `screens/${s.shot}.webp`, alt: `MyNotch ${s.title} screen` });
  // Swap after decoding so a slow connection never shows an empty screen.
  img.decode().catch(() => {}).then(() => { if (step === next) $("tour-shot").replaceChildren(img); });
  for (const near of [SHOTS[step + 1], SHOTS[step - 1]]) if (near) new Image().src = `screens/${near.shot}.webp`;
  press(dockButtons, dockButtons[step]);
  if (dock.scrollWidth > dock.clientWidth) dock.scrollTo({ left: dockButtons[step].offsetLeft - dock.clientWidth / 2, behavior: smooth });
  $("tour-caption").innerHTML = `<b>${s.title}</b><span>${s.desc}</span><small>${step + 1} of ${SHOTS.length}</small>`;
}
const tourRange = () => tour.offsetHeight - innerHeight + 57;
function onScroll() {
  const progress = Math.min(Math.max((57 - tour.getBoundingClientRect().top) / tourRange(), 0), 1);
  $("tour-progress").style.transform = `scaleX(${progress})`;
  showStep(Math.min(Math.floor(progress * SHOTS.length), SHOTS.length - 1));
}
addEventListener("scroll", onScroll, { passive: true });
addEventListener("resize", onScroll);
onScroll();
document.addEventListener("click", (e) => {
  const button = e.target.closest("[data-goto], [data-module]");
  if (!button) return;
  const index = SHOTS.findIndex((s) => s.id === (button.dataset.goto ?? button.dataset.module));
  // From the Dock the jump is instant: a smooth scroll would flash every screen in between.
  scrollTo({ top: scrollY + tour.getBoundingClientRect().top - 57 + ((index + 0.5) / SHOTS.length) * tourRange(), behavior: "instant" });
});

// ---------- SVG bezier beams ----------
const hubDots = $("hub-dots");
hubDots.innerHTML = SHOTS.map((m) => `<i style="--hue:${m.hue}"></i>`).join("");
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

// ---------- install steps ----------
const screen = $("screen");
const stepsEl = $("steps");
const instCap = $("inst-caption");
const STEP_CAPTIONS = [
  "Clone the repo and add your Apple Development team ID to Config/Local.xcconfig.",
  "Run Scripts/install.sh to build Release, verify signatures, and install into /Applications.",
  "Turn on Launch at Login from the menu bar and grant permissions as you use each feature.",
  "Hover over the notch or press your global shortcut to reveal all 17 modules.",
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
      document.createTextNode(", macOS 27 or later, English and Korean. "),
      link
    );
  })
  .catch(() => {});
