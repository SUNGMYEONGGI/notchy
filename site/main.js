const REPO = "SUNGMYEONGGI/notchy";
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (id) => document.getElementById(id);

const MODULES = [
  { id: "home", title: "홈", hue: "#9aa0b2", img: "home", desc: "음악, 타이머, 일정, 할 일, 시스템, 사용 기록, 생활 요약을 한 화면에 모아 각 탭으로 바로 이동합니다." },
  { id: "media", title: "음악", hue: "#54e085", img: "media", desc: "Spotify 곡 정보와 진행 시간을 보고 이전·재생·다음과 선택형 앨범 커버를 제어합니다." },
  { id: "files", title: "파일 보관함", hue: "#66b3ff", img: "files", desc: "원본을 건드리지 않고 북마크로 보관하며 PDF 병합·분할·회전과 이미지 변환·OCR을 실행합니다." },
  { id: "clipboard", title: "클립보드", hue: "#fab35c", img: "clipboard", desc: "비밀 내용과 제외 앱을 거른 텍스트 기록 검색, 스니펫, 보존 기간 설정을 제공합니다." },
  { id: "timer", title: "타이머", hue: "#ff805c", img: "timer", desc: "일반 타이머와 뽀모도로를 단조 시계 기준으로 보정하고 집중 시간을 사용 기록에 자동 연동합니다." },
  { id: "calendar", title: "일정", hue: "#ff7078", img: "calendar", desc: "EventKit 읽기 권한으로 오늘 일정과 회의 링크를 보여 주고 숨김 상태에서도 시스템 알림을 보냅니다." },
  { id: "tasks", title: "할 일", hue: "#5cd6d1", img: "tasks", desc: "로컬 체크리스트, D-day 데드라인, 선택적 미리 알림 연동을 한글 조합 손실 없이 다룹니다." },
  { id: "system", title: "시스템", hue: "#9edb66", img: "system", desc: "배터리, CPU, 메모리, 네트워크 속도와 잠자기 방지(Keep Awake)를 한곳에서 관리합니다." },
  { id: "workspace", title: "작업 공간", hue: "#8f9eff", img: "workspace", desc: "앱·폴더·파일·URL 프로필을 한 번에 열고, 선택형 손쉬운 사용 권한으로 창 위치를 복원합니다." },
  { id: "launcher", title: "초성 실행기", hue: "#8f9eff", img: "launcher", desc: "앱·프로필·바로가기·스크립트를 한글 초성(ㅅㅍ → 스포티파이)과 부분 일치로 즉시 실행합니다." },
  { id: "developer", title: "개발", hue: "#5cccf5", img: "developer", desc: "읽기 전용 Git 상태, 로컬 포트 조회·종료 확인, 터미널/SSH 바로가기, 로컬 Docker 소켓을 보여 줍니다." },
  { id: "research", title: "연구", hue: "#ed94e6", img: "research", desc: "시간대·AoE 학회 마감일, 폴더·Zotero 링크, BibTeX/CSL JSON 논문 목록을 관리합니다." },
  { id: "latex", title: "LaTeX", hue: "#ed94e6", img: "latex", desc: "안전 플래그(-norc, -no-shell-escape)로 캐시 빌드하고 오류·경고·조판 로그를 해석합니다." },
  { id: "usage", title: "사용 기록", hue: "#f59e6b", img: "usage", desc: "키 입력 수집 없이 활성 앱 Bundle ID와 유휴 시간, 집중·완료 할 일을 집계해 CSV로 내보냅니다." },
  { id: "life", title: "생활", hue: "#ff8fb3", img: "life", desc: "습관 주간 달성률, 수동 지출·예산·구독 결제일 알림, EMOM/AMRAP/인터벌 운동 타이머를 담았습니다." },
  { id: "automation", title: "자동화", hue: "#e6cc75", img: "automation", desc: "일정·앱·폴더·기기 이벤트 규칙을 킬 스위치·쿨다운·Dry-run·확인 대기·자동 중지로 안전 실행합니다." },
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
  const text = new Date().toLocaleTimeString("ko-KR", { hour: "numeric", minute: "2-digit", hour12: true });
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
  if (toggleBtn) toggleBtn.textContent = next ? "접기" : "펼치기";
}

function showModule(index, { scroll = false } = {}) {
  currentMod = (index + MODULES.length) % MODULES.length;
  const mod = MODULES[currentMod];
  setOpen(true);
  if (notchImg) {
    notchImg.src = `screens/${mod.img}.webp`;
    notchImg.alt = `MyNotch ${mod.title} 모듈 화면`;
  }
  if (caption) caption.innerHTML = `<b>${mod.title}</b> — ${mod.desc}`;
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
  "SwiftUI", "AppKit NSPanel", "Spotify AppleScript", "EventKit 캘린더", "미리 알림",
  "PDFKit", "Vision OCR", "CoreAudio", "Git 읽기 전용", "Docker 로컬 소켓",
  "Zotero BibTeX / CSL", "LaTeX 로그 파서", "Carbon 전역 단축키", "Accessibility 창 배치",
  "JSONStore 0600", "ProcessRunner", "Redactor 비밀 가림",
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
  ["#8f9eff", "ContextSwitcher: Xcode → 개발 탭", "전환", "safe"],
  ["#5cccf5", "GitClient: core.fsmonitor=false", "읽기 전용", "ok"],
  ["#fab35c", "Clipboard: 비밀번호 관리자 앱 차단", "제외됨", "safe"],
  ["#e6cc75", "Automation: PDF 정리 규칙 dry-run", "테스트", "ok"],
  ["#e6cc75", "ScriptLibrary: chmod go-w 검사 통과", "허용", "ok"],
  ["#e6cc75", "Automation: 임시 파일 정리 스크립트", "확인 대기", "wait"],
  ["#e6cc75", "Redactor: token=••• 가림 처리", "보호됨", "safe"],
  ["#66b3ff", "JSONStore: notes.json (0600 교체)", "저장됨", "ok"],
  ["#9edb66", "Soak: CPU 0.06% · RSS 63MB", "안정", "ok"],
  ["#ed94e6", "TexBuilder: -no-shell-escape 빌드", "격리됨", "safe"],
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
  "저장소를 받고 Config/Local.xcconfig에 Apple Development 팀 ID를 적습니다.",
  "Scripts/install.sh로 Release 빌드·서명 검증 후 /Applications에 설치합니다.",
  "메뉴 막대에서 실행·로그인 시 실행을 켜고 필요한 기능만 권한을 허용합니다.",
  "노치에 포인터를 올리면 16개 모듈이 펼쳐지고 전역 단축키로 즉시 열립니다.",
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
      btn.textContent = "복사됨";
    } catch {
      btn.textContent = "⌘C로 복사";
      getSelection()?.selectAllChildren(btn.previousElementSibling);
    }
    setTimeout(() => (btn.textContent = "복사"), 1600);
  });
}

// ---------- latest release / tag info ----------
fetch(`https://api.github.com/repos/${REPO}/tags?per_page=1`)
  .then((r) => (r.ok ? r.json() : null))
  .then((tags) => {
    const el = $("release");
    const tag = Array.isArray(tags) ? tags[0] : null;
    if (!el || !tag?.name) return;
    el.innerHTML = `최신 태그 <strong>${tag.name}</strong> · Apple Silicon MacBook(노치 화면) · macOS 27 이상 · <a href="https://github.com/${REPO}/tree/${tag.name}">릴리스 소스 보기</a>`;
  })
  .catch(() => {});
