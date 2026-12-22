// Talks to a running Orchard over its debugging port. Used by smoke.ps1.
const [step, detail] = process.argv.slice(2);
const pages = await (await fetch("http://127.0.0.1:9333/json")).json();
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

/** Opens a page by name and returns a function that runs code in it. */
async function page(name) {
  const target = pages.find((p) => p.url.includes(`/${name}.html`));
  if (!target) throw new Error(`no ${name} page among ${pages.map((p) => p.url)}`);
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((r, no) => ((socket.onopen = r), (socket.onerror = no)));
  let id = 0;
  const waiting = new Map();
  const problems = [];
  socket.onmessage = ({ data }) => {
    const m = JSON.parse(data);
    if (m.id) waiting.get(m.id)?.(m);
    if (m.method === "Runtime.exceptionThrown") problems.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
    if (m.method === "Runtime.consoleAPICalled" && m.params.type === "error") problems.push(m.params.args.map((a) => a.value ?? a.description).join(" "));
  };
  const send = (method, params) => new Promise((r) => (waiting.set(++id, r), socket.send(JSON.stringify({ id, method, params }))));
  await send("Runtime.enable");
  await wait(300);
  const run = async (expression) => {
    const { result } = await send("Runtime.evaluate", { expression: `(async () => (${expression}))()`, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
    return result.result.value;
  };
  return { run, problems };
}

function expect(what, ok, detail = "") {
  console.log(`      ${ok ? "ok" : "NOT OK"}: ${what} ${detail}`);
  if (!ok) process.exitCode = 1;
}
const invoke = (name, args = {}) => `await window.__TAURI__.core.invoke(${JSON.stringify(name)}, ${JSON.stringify(args)})`;

const steps = {
  async quit() {
    const { run } = await page("dock");
    run(invoke("quit")).catch(() => {});
    await wait(500);
  },
  async away() {
    const { run } = await page("dock");
    console.log(await run(`document.querySelector(".stage").classList.contains("away")`));
  },
  /** Prints where the Launchpad icon is, for a real mouse to click. */
  async where() {
    const { run } = await page("dock");
    console.log(await run(`(() => { const b = document.querySelector('[aria-label="Launchpad"]').getBoundingClientRect(); return [screenX + b.x + b.width / 2, screen.height - innerHeight + b.y + b.height / 2].map((v) => Math.round(v * devicePixelRatio)).join(" ") })()`));
  },
  async launch() {
    const { run } = await page("dock");
    await run(invoke("launch", { id: detail }));
  },
  async weather() {
    const { run } = await page("dock");
    const [place] = await run(invoke("find_places", { query: "Lagos" }));
    expect("finds a place", place?.name === "Lagos", JSON.stringify(place));
    await run(invoke("settings_patch", { patch: { weather: { places: [place] } } }));
    let text = "";
    for (let i = 0; i < 40 && !/\d°/.test(text); i++) {
      await wait(500);
      text = await run(`document.querySelector(".reading")?.textContent ?? ""`);
    }
    const shown = /-?\d+°Lagos/.test(text);
    if (!shown) {
      // GitHub's machines share addresses, and the free service limits each one.
      const direct = await fetch(`https://api.open-meteo.com/v1/forecast?latitude=${place.lat}&longitude=${place.lon}&current=temperature_2m`);
      console.log(`      the service itself says ${direct.status}: ${(await direct.text()).slice(0, 160)}`);
      if (direct.status === 429) return console.log("      skipped: this machine is over the service's limit");
    }
    expect("dock shows the temperature", shown, text);
  },
  async spotlight() {
    const { run } = await page("spotlight");
    await run(invoke("view_toggle", { view: "spotlight" }));
    await wait(700);
    await run(`(document.querySelector("input").value = "note", document.querySelector("input").dispatchEvent(new Event("input")), 1)`);
    await wait(1200);
    const hits = await run(`[...document.querySelectorAll(".hit b")].map((b) => b.textContent)`);
    expect("finds installed apps", hits.some((h) => /notepad/i.test(h)), hits.join(", "));
  },
  async control() {
    const { run } = await page("menubar");
    await run(invoke("view_close", { view: "spotlight" }));
    await wait(400);
    await run(`(document.querySelector("[data-kind=control]").dispatchEvent(new PointerEvent("pointerdown", { button: 0 })), 1)`);
    await wait(900);
    const panel = await page("popover");
    expect("Control Center opens", await panel.run(`Boolean(document.querySelector(".panel.control"))`));
  },
  async launchpad() {
    const { run } = await page("launchpad");
    await run(invoke("view_close", { view: "popover" }));
    await wait(400);
    await run(invoke("view_toggle", { view: "launchpad" }));
    await wait(900);
    const count = await run(`document.querySelectorAll(".cell").length`);
    expect("lists installed apps", count > 5, `${count} apps`);
  },
  async apps() {
    const { run } = await page("dock");
    await run(invoke("view_close", { view: "launchpad" }));
    const state = await run(invoke("state"));
    expect("knows what's running", state.windows.length > 0, state.windows.map((w) => w.name).join(", "));
    expect("reads the network", Boolean(state.system.network), JSON.stringify(state.system.network));
    console.log(`      hidden apps: ${state.tray.map((t) => `${t.name}${t.icon ? "" : " (no icon)"}`).join(", ") || "none"}`);
    const first = state.windows[0].app;
    await run(invoke("settings_patch", { patch: { iconStyle: "dark", appearance: "dark", wallpaper: "dragon", apps: { [first]: { name: "My Terminal", symbol: "rocket", plate: "#5E5CE6" } } } }));
    await wait(1500);
    expect("restyles an app", await run(`Boolean(document.querySelector('[aria-label="My Terminal"]'))`));
    for (const name of ["menubar", "dock", "island", "popover", "spotlight", "launchpad"]) {
      const { problems } = await page(name);
      expect(`no errors in ${name}`, problems.length === 0, problems.join(" | "));
    }
  },
};
await steps[step]();
process.exit();
