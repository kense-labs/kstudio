import "electrobun/view";

type WebviewEl = HTMLElement & {
	loadURL: (url: string) => void;
	goBack: () => void;
	goForward: () => void;
	reload?: () => void;
	stop?: () => void;
	findInPage?: (
		text: string,
		opts?: { forward?: boolean; matchCase?: boolean },
	) => void;
	stopFindInPage?: () => void;
	setPageZoom?: (zoom: number) => void;
	getPageZoom?: () => number;
	openDevTools?: () => void;
	closeDevTools?: () => void;
	toggleDevTools?: () => void;
	on: (event: string, handler: (event: { detail?: unknown }) => void) => void;
};

function urlFromNewWindowDetail(detail: unknown): string | null {
	if (typeof detail === "string") {
		try {
			const parsed = JSON.parse(detail) as { url?: unknown };
			if (typeof parsed.url === "string") return normalizeUrl(parsed.url);
		} catch {
			return normalizeUrl(detail);
		}
		return null;
	}
	if (detail && typeof detail === "object" && "url" in detail) {
		const url = (detail as { url?: unknown }).url;
		if (typeof url === "string") return normalizeUrl(url);
	}
	return null;
}

type Tab = {
	id: number;
	url: string;
	title: string;
	loading: boolean;
	canBack: boolean;
	canForward: boolean;
	zoom: number;
	webview: WebviewEl;
};

const RECENT_KEY = "kstudio-browser-recent";
const RECENT_MAX = 20;
const BOOKMARK_KEY = "kstudio-browser-bookmarks";
const BOOKMARK_MAX = 40;
const SESSION_KEY = "kstudio-browser-session";

const urlInput = document.querySelector<HTMLInputElement>("#url-input");
const schemeLock = document.querySelector<HTMLElement>("#scheme-lock");
const goButton = document.querySelector<HTMLButtonElement>("#go");
const backButton = document.querySelector<HTMLButtonElement>("#back");
const forwardButton = document.querySelector<HTMLButtonElement>("#forward");
const reloadButton = document.querySelector<HTMLButtonElement>("#reload");
const stopButton = document.querySelector<HTMLButtonElement>("#stop");
const newTabButton = document.querySelector<HTMLButtonElement>("#new-tab");
const bookmarkButton = document.querySelector<HTMLButtonElement>("#bookmark");
const historyButton = document.querySelector<HTMLButtonElement>("#history");
const zoomInButton = document.querySelector<HTMLButtonElement>("#zoom-in");
const zoomOutButton = document.querySelector<HTMLButtonElement>("#zoom-out");
const tabsEl = document.querySelector<HTMLElement>("#tabs");
const bookmarksEl = document.querySelector<HTMLElement>("#bookmarks");
const viewsEl = document.querySelector<HTMLElement>("#views");
const suggestEl = document.querySelector<HTMLElement>("#suggest");
const statusEl = document.querySelector<HTMLElement>("#status");
const downloadsEl = document.querySelector<HTMLElement>("#downloads");
const ntpEl = document.querySelector<HTMLElement>("#ntp");
const ntpBookmarks = document.querySelector<HTMLElement>("#ntp-bookmarks");
const ntpRecent = document.querySelector<HTMLElement>("#ntp-recent");
const findBar = document.querySelector<HTMLElement>("#find-bar");
const findInput = document.querySelector<HTMLInputElement>("#find-input");
const findPrev = document.querySelector<HTMLButtonElement>("#find-prev");
const findNext = document.querySelector<HTMLButtonElement>("#find-next");
const findClose = document.querySelector<HTMLButtonElement>("#find-close");
const ctxMenu = document.querySelector<HTMLElement>("#ctx-menu");

if (
	!urlInput ||
	!schemeLock ||
	!goButton ||
	!backButton ||
	!forwardButton ||
	!reloadButton ||
	!stopButton ||
	!newTabButton ||
	!bookmarkButton ||
	!historyButton ||
	!zoomInButton ||
	!zoomOutButton ||
	!tabsEl ||
	!bookmarksEl ||
	!viewsEl ||
	!suggestEl ||
	!statusEl ||
	!downloadsEl ||
	!ctxMenu ||
	!ntpEl ||
	!ntpBookmarks ||
	!ntpRecent ||
	!findBar ||
	!findInput ||
	!findPrev ||
	!findNext ||
	!findClose
) {
	throw new Error("Browser UI is incomplete");
}

type CtxItem = { label: string; run: () => void | Promise<void> };

function hideContextMenu() {
	ctxMenu.hidden = true;
	ctxMenu.replaceChildren();
}

function showContextMenu(x: number, y: number, items: CtxItem[]) {
	ctxMenu.replaceChildren();
	for (const item of items) {
		const btn = document.createElement("button");
		btn.type = "button";
		btn.className = "ctx-item";
		btn.setAttribute("role", "menuitem");
		btn.textContent = item.label;
		btn.addEventListener("click", () => {
			hideContextMenu();
			void item.run();
		});
		ctxMenu.append(btn);
	}
	ctxMenu.hidden = false;
	const pad = 8;
	const maxX = window.innerWidth - ctxMenu.offsetWidth - pad;
	const maxY = window.innerHeight - ctxMenu.offsetHeight - pad;
	ctxMenu.style.left = `${Math.max(pad, Math.min(x, maxX))}px`;
	ctxMenu.style.top = `${Math.max(pad, Math.min(y, maxY))}px`;
}

document.addEventListener("click", () => hideContextMenu());
document.addEventListener("keydown", (event) => {
	if (event.key === "Escape") hideContextMenu();
});

async function copyText(text: string): Promise<boolean> {
	try {
		await navigator.clipboard.writeText(text);
		return true;
	} catch {
		return false;
	}
}

function normalizeUrl(raw: string): string | null {
	const value = raw.trim();
	if (!value) return null;
	const withScheme = /^[a-z][a-z0-9+.-]*:/i.test(value)
		? value
		: `https://${value}`;
	try {
		const parsed = new URL(withScheme);
		const scheme = parsed.protocol.replace(/:$/, "").toLowerCase();
		if (
			scheme === "javascript" ||
			scheme === "data" ||
			scheme === "vbscript" ||
			scheme === "file"
		) {
			return null;
		}
		if (scheme !== "http" && scheme !== "https" && scheme !== "about") {
			return null;
		}
		return parsed.toString();
	} catch {
		return null;
	}
}

function titleFromUrl(url: string): string {
	try {
		const host = new URL(url).hostname;
		return host || url;
	} catch {
		return url;
	}
}

function glyphFromUrl(url: string): string {
	const host = titleFromUrl(url);
	return (host[0] ?? "?").toUpperCase();
}

function initialUrl(): string {
	const hash = decodeURIComponent(location.hash.replace(/^#/, ""));
	return normalizeUrl(hash) ?? "https://example.com";
}

function loadRecent(): string[] {
	try {
		const raw = localStorage.getItem(RECENT_KEY);
		if (!raw) return [];
		const parsed = JSON.parse(raw) as unknown;
		return Array.isArray(parsed)
			? parsed.filter((u): u is string => typeof u === "string")
			: [];
	} catch {
		return [];
	}
}

function saveRecent(url: string) {
	const next = [url, ...loadRecent().filter((u) => u !== url)].slice(
		0,
		RECENT_MAX,
	);
	localStorage.setItem(RECENT_KEY, JSON.stringify(next));
}

type Bookmark = { url: string; title: string };

function loadBookmarks(): Bookmark[] {
	try {
		const raw = localStorage.getItem(BOOKMARK_KEY);
		if (!raw) return [];
		const parsed = JSON.parse(raw) as unknown;
		if (!Array.isArray(parsed)) return [];
		return parsed
			.filter(
				(b): b is Bookmark =>
					typeof b === "object" &&
					b !== null &&
					typeof (b as Bookmark).url === "string",
			)
			.map((b) => ({
				url: b.url,
				title: typeof b.title === "string" && b.title ? b.title : titleFromUrl(b.url),
			}));
	} catch {
		return [];
	}
}

function saveBookmarks(items: Bookmark[]) {
	localStorage.setItem(
		BOOKMARK_KEY,
		JSON.stringify(items.slice(0, BOOKMARK_MAX)),
	);
}

function isBookmarked(url: string): boolean {
	return loadBookmarks().some((b) => b.url === url);
}

function renderBookmarks() {
	bookmarksEl.replaceChildren();
	for (const item of loadBookmarks()) {
		const btn = document.createElement("button");
		btn.type = "button";
		btn.className = "bookmark-chip";
		btn.textContent = item.title;
		btn.title = item.url;
		btn.addEventListener("click", () => {
			urlInput.value = item.url;
			navigateActive();
		});
		btn.addEventListener("contextmenu", (event) => {
			event.preventDefault();
			saveBookmarks(loadBookmarks().filter((b) => b.url !== item.url));
			renderBookmarks();
			syncBookmarkButton();
			setStatus(`已移除书签 ${item.title}`);
		});
		bookmarksEl.append(btn);
	}
	pushChromeState();
}

function syncBookmarkButton() {
	const tab = activeTab();
	const on = tab ? isBookmarked(tab.url) : false;
	bookmarkButton.textContent = on ? "Saved" : "Bookmark";
	bookmarkButton.setAttribute("aria-pressed", on ? "true" : "false");
	pushChromeState();
}

function toggleBookmark() {
	const tab = activeTab();
	if (!tab) return;
	const items = loadBookmarks();
	if (items.some((b) => b.url === tab.url)) {
		saveBookmarks(items.filter((b) => b.url !== tab.url));
		setStatus(`已移除书签 ${tab.title}`);
	} else {
		saveBookmarks([{ url: tab.url, title: tab.title }, ...items]);
		setStatus(`已添加书签 ${tab.title}`);
	}
	renderBookmarks();
	syncBookmarkButton();
}

let nextId = 1;
const tabs: Tab[] = [];
let activeId = 0;
let dragId: number | null = null;
let suggestIndex = -1;

function activeTab(): Tab | undefined {
	return tabs.find((tab) => tab.id === activeId);
}

function setStatus(text: string, loading = false) {
	statusEl.textContent = text;
	statusEl.classList.toggle("loading", loading);
}

function pushDownload(name: string, state: string) {
	downloadsEl.hidden = false;
	const row = document.createElement("div");
	row.className = "download-row";
	row.title = "点击复制路径";
	const label = document.createElement("span");
	label.textContent = name;
	const st = document.createElement("span");
	st.className = "state";
	st.textContent = state;
	row.append(label, st);
	row.addEventListener("click", async () => {
		if (await copyText(name)) {
			setStatus(`已复制下载路径：${name}`);
		} else {
			setStatus(name);
		}
	});
	downloadsEl.prepend(row);
	while (downloadsEl.children.length > 8) {
		downloadsEl.lastElementChild?.remove();
	}
}

function fillNtpList(el: HTMLElement, urls: string[]) {
	el.replaceChildren();
	for (const url of urls.slice(0, 12)) {
		const btn = document.createElement("button");
		btn.type = "button";
		btn.className = "bookmark-chip";
		btn.textContent = titleFromUrl(url);
		btn.title = url;
		btn.addEventListener("click", () => {
			urlInput.value = url;
			navigateActive();
		});
		el.append(btn);
	}
}

function syncNtp() {
	const tab = activeTab();
	const show = Boolean(tab && (tab.url === "about:blank" || tab.url.startsWith("about:blank")));
	ntpEl.hidden = !show;
	if (show) {
		fillNtpList(
			ntpBookmarks,
			loadBookmarks().map((b) => b.url),
		);
		fillNtpList(ntpRecent, loadRecent());
	}
}

function syncSchemeLock(url: string | undefined) {
	schemeLock.classList.remove("https", "http", "other");
	if (!url) {
		schemeLock.textContent = "·";
		schemeLock.title = "协议";
		return;
	}
	try {
		const scheme = new URL(url).protocol.replace(/:$/, "").toLowerCase();
		if (scheme === "https") {
			schemeLock.textContent = "L";
			schemeLock.classList.add("https");
			schemeLock.title = "HTTPS";
		} else if (scheme === "http") {
			schemeLock.textContent = "!";
			schemeLock.classList.add("http");
			schemeLock.title = "HTTP（未加密）";
		} else {
			schemeLock.textContent = "·";
			schemeLock.classList.add("other");
			schemeLock.title = scheme;
		}
	} catch {
		schemeLock.textContent = "·";
		schemeLock.title = "协议";
	}
}

function syncChrome() {
	const tab = activeTab();
	backButton.disabled = !tab || !tab.canBack;
	forwardButton.disabled = !tab || !tab.canForward;
	const loading = Boolean(tab?.loading);
	reloadButton.hidden = loading;
	stopButton.hidden = !loading;
	syncNtp();
	syncSchemeLock(tab?.url);
	if (!tab) {
		setStatus("");
		return;
	}
	if (loading) {
		setStatus(`加载中… ${tab.url}`, true);
	} else {
		setStatus(tab.url);
	}
	pushChromeState();
}

function renderSuggest(query: string) {
	const q = query.trim().toLowerCase();
	const items = loadRecent().filter((u) => !q || u.toLowerCase().includes(q));
	suggestEl.replaceChildren();
	if (items.length === 0 || document.activeElement !== urlInput) {
		suggestEl.hidden = true;
		suggestIndex = -1;
		return;
	}
	suggestEl.hidden = false;
	items.slice(0, 8).forEach((url, index) => {
		const btn = document.createElement("button");
		btn.type = "button";
		btn.className = `suggest-item${index === suggestIndex ? " active" : ""}`;
		btn.textContent = url;
		btn.addEventListener("mousedown", (event) => {
			event.preventDefault();
			urlInput.value = url;
			suggestEl.hidden = true;
			navigateActive();
		});
		suggestEl.append(btn);
	});
}

function tabsWire(): string {
	return tabs
		.map(
			(tab) =>
				`${tab.id}|${tab.title.replace(/[|;]/g, " ")}|${
					tab.id === activeId ? "1" : "0"
				}`,
		)
		.join(";");
}

function bookmarksWire(): string {
	return loadBookmarks()
		.map(
			(b) =>
				`${b.title.replace(/[|;]/g, " ")}|${b.url.replace(/;/g, "%3B")}`,
		)
		.join(";");
}

function pushChromeState() {
	const frame = document.querySelector<HTMLIFrameElement>("#kui-chrome-frame");
	const win = frame?.contentWindow as
		| (Window & {
				setChromeState?: (
					url: string,
					canBack: boolean,
					canForward: boolean,
					loading: boolean,
					bookmarked: boolean,
					tabsWire: string,
					bookmarksWire: string,
				) => void;
		  })
		| null
		| undefined;
	const tab = activeTab();
	win?.setChromeState?.(
		tab?.url ?? urlInput.value,
		Boolean(tab?.canBack),
		Boolean(tab?.canForward),
		Boolean(tab?.loading),
		tab ? isBookmarked(tab.url) : false,
		tabsWire(),
		bookmarksWire(),
	);
}

function renderTabs() {
	tabsEl.replaceChildren();
	for (const tab of tabs) {
		const btn = document.createElement("button");
		btn.type = "button";
		btn.className = `tab${tab.id === activeId ? " active" : ""}${
			dragId === tab.id ? " dragging" : ""
		}`;
		btn.setAttribute("role", "tab");
		btn.setAttribute("aria-selected", tab.id === activeId ? "true" : "false");
		btn.draggable = true;
		btn.dataset.tabId = String(tab.id);

		const fav = document.createElement("span");
		fav.className = "tab-favicon";
		fav.textContent = glyphFromUrl(tab.url);

		const title = document.createElement("span");
		title.className = "tab-title";
		title.textContent = tab.loading ? `… ${tab.title}` : tab.title;

		const close = document.createElement("button");
		close.type = "button";
		close.className = "tab-close";
		close.setAttribute("aria-label", "Close tab");
		close.textContent = "x";
		close.addEventListener("click", (event) => {
			event.stopPropagation();
			closeTab(tab.id);
		});

		btn.append(fav, title, close);
		btn.addEventListener("click", () => activateTab(tab.id));
		btn.addEventListener("contextmenu", (event) => {
			event.preventDefault();
			event.stopPropagation();
			showContextMenu(event.clientX, event.clientY, [
				{
					label: "关闭标签",
					run: () => closeTab(tab.id),
				},
				{
					label: "关闭其他标签",
					run: () => {
						for (const other of [...tabs]) {
							if (other.id !== tab.id) closeTab(other.id);
						}
						activateTab(tab.id);
					},
				},
				{
					label: "复制网址",
					run: async () => {
						if (await copyText(tab.url)) {
							setStatus(`已复制 ${tab.url}`);
						}
					},
				},
				{
					label: "以隐私标签打开",
					run: () => {
						createTab(tab.url, { private: true });
						setStatus("已打开隐私标签");
					},
				},
			]);
		});
		btn.addEventListener("dragstart", () => {
			dragId = tab.id;
			btn.classList.add("dragging");
		});
		btn.addEventListener("dragend", () => {
			dragId = null;
			renderTabs();
		});
		btn.addEventListener("dragover", (event) => {
			event.preventDefault();
		});
		btn.addEventListener("drop", (event) => {
			event.preventDefault();
			if (dragId === null || dragId === tab.id) return;
			const from = tabs.findIndex((t) => t.id === dragId);
			const to = tabs.findIndex((t) => t.id === tab.id);
			if (from < 0 || to < 0) return;
			const [moved] = tabs.splice(from, 1);
			if (!moved) return;
			tabs.splice(to, 0, moved);
			dragId = null;
			renderTabs();
		});
		tabsEl.append(btn);
	}
	pushChromeState();
}

function activateTab(id: number) {
	const tab = tabs.find((item) => item.id === id);
	if (!tab) return;
	activeId = id;
	for (const item of tabs) {
		if (item.id === id) {
			item.webview.removeAttribute("hidden");
		} else {
			item.webview.setAttribute("hidden", "");
		}
	}
	urlInput.value = tab.url;
	renderTabs();
	syncChrome();
	syncBookmarkButton();
}

function closeTab(id: number) {
	const index = tabs.findIndex((tab) => tab.id === id);
	if (index < 0) return;
	const [removed] = tabs.splice(index, 1);
	removed?.webview.remove();
	if (tabs.length === 0) {
		createTab("about:blank");
		return;
	}
	if (activeId === id) {
		const next = tabs[Math.min(index, tabs.length - 1)];
		if (next) activateTab(next.id);
	} else {
		renderTabs();
		syncChrome();
	}
}

function markLoading(tab: Tab, loading: boolean) {
	tab.loading = loading;
	if (tab.id === activeId) {
		renderTabs();
		syncChrome();
	}
}

function createTab(url: string, opts?: { private?: boolean }) {
	const normalized = normalizeUrl(url) ?? "https://example.com";
	const webview = document.createElement("electrobun-webview") as WebviewEl;
	webview.setAttribute("src", normalized);
	webview.setAttribute("sandbox", "");
	webview.setAttribute("hidden", "");
	if (opts?.private) {
		webview.setAttribute("partition", `private-${Date.now()}`);
	}

	const tab: Tab = {
		id: nextId++,
		url: normalized,
		title: titleFromUrl(normalized),
		loading: true,
		canBack: false,
		canForward: false,
		zoom: 1,
		webview,
	};

	webview.on("will-navigate", () => {
		markLoading(tab, true);
	});
	const onNavigated = (event: { detail?: unknown }) => {
		if (typeof event.detail === "string") {
			tab.url = event.detail;
			tab.title = titleFromUrl(event.detail);
			saveRecent(event.detail);
			if (tab.id === activeId) {
				urlInput.value = event.detail;
			}
		}
		tab.canBack = true;
		markLoading(tab, false);
		renderTabs();
		syncChrome();
	};
	webview.on("did-navigate", onNavigated);
	webview.on("did-navigate-in-page", onNavigated);
	webview.on("dom-ready", () => {
		markLoading(tab, false);
	});
	webview.on("load-finished", () => {
		markLoading(tab, false);
	});
	webview.on("load-started", () => {
		markLoading(tab, true);
	});
	webview.on("download-started", (event) => {
		const detail =
			typeof event.detail === "string"
				? event.detail
				: "下载已开始";
		setStatus(String(detail), true);
		pushDownload(String(detail), "进行中");
	});
	webview.on("download-completed", (event) => {
		const detail =
			typeof event.detail === "string"
				? event.detail
				: "下载完成";
		setStatus(String(detail));
		pushDownload(String(detail), "完成");
	});
	webview.on("download-failed", () => {
		setStatus("下载失败");
		pushDownload("下载", "失败");
	});
	webview.on("new-window-open", (event) => {
		const url = urlFromNewWindowDetail(event.detail);
		if (!url) {
			setStatus("无法打开新窗口目标");
			return;
		}
		createTab(url);
		setStatus(`新标签 ${url}`);
	});

	viewsEl.append(webview);
	tabs.push(tab);
	saveRecent(normalized);
	activateTab(tab.id);
	markLoading(tab, true);
}

function navigateActive() {
	const tab = activeTab();
	if (!tab) return;
	const url = normalizeUrl(urlInput.value);
	if (!url) {
		setStatus("网址无效或协议不允许");
		return;
	}
	tab.url = url;
	tab.title = titleFromUrl(url);
	tab.canForward = false;
	markLoading(tab, true);
	tab.webview.loadURL(url);
	urlInput.value = url;
	saveRecent(url);
	suggestEl.hidden = true;
	document.body.classList.remove("kui-edit-url");
	renderTabs();
}

function adjustZoom(delta: number) {
	const tab = activeTab();
	if (!tab) return;
	const next = Math.min(3, Math.max(0.5, Number((tab.zoom + delta).toFixed(2))));
	tab.zoom = next;
	if (typeof tab.webview.setPageZoom === "function") {
		tab.webview.setPageZoom(next);
	}
	setStatus(`缩放 ${Math.round(next * 100)}%`);
}

function openFind() {
	findBar.hidden = false;
	findInput.focus();
	findInput.select();
}

function closeFind() {
	findBar.hidden = true;
	const tab = activeTab();
	tab?.webview.stopFindInPage?.();
}

function runFind(forward: boolean) {
	const tab = activeTab();
	const text = findInput.value;
	if (!tab || !text) return;
	tab.webview.findInPage?.(text, { forward, matchCase: false });
}

function isMeta(event: KeyboardEvent): boolean {
	return event.metaKey || event.ctrlKey;
}

goButton.addEventListener("click", navigateActive);
urlInput.addEventListener("keydown", (event) => {
	if (event.key === "Enter") {
		event.preventDefault();
		if (suggestIndex >= 0 && !suggestEl.hidden) {
			const item = suggestEl.children[suggestIndex] as
				| HTMLButtonElement
				| undefined;
			if (item) {
				urlInput.value = item.textContent ?? urlInput.value;
			}
		}
		navigateActive();
		return;
	}
	if (event.key === "ArrowDown" && !suggestEl.hidden) {
		event.preventDefault();
		suggestIndex = Math.min(suggestIndex + 1, suggestEl.children.length - 1);
		renderSuggest(urlInput.value);
	}
	if (event.key === "ArrowUp" && !suggestEl.hidden) {
		event.preventDefault();
		suggestIndex = Math.max(suggestIndex - 1, 0);
		renderSuggest(urlInput.value);
	}
	if (event.key === "Escape") {
		suggestEl.hidden = true;
	}
});
urlInput.addEventListener("input", () => {
	suggestIndex = -1;
	renderSuggest(urlInput.value);
});
urlInput.addEventListener("focus", () => renderSuggest(urlInput.value));
urlInput.addEventListener("blur", () => {
	window.setTimeout(() => {
		suggestEl.hidden = true;
		if (!suggestEl.contains(document.activeElement)) {
			document.body.classList.remove("kui-edit-url");
		}
	}, 120);
});

backButton.addEventListener("click", () => {
	const tab = activeTab();
	if (!tab) return;
	tab.canForward = true;
	tab.webview.goBack();
	syncChrome();
});
forwardButton.addEventListener("click", () => activeTab()?.webview.goForward());
reloadButton.addEventListener("click", () => {
	const tab = activeTab();
	if (!tab) return;
	markLoading(tab, true);
	if (typeof tab.webview.reload === "function") {
		tab.webview.reload();
	} else {
		tab.webview.loadURL(tab.url);
	}
});
stopButton.addEventListener("click", () => {
	const tab = activeTab();
	if (!tab) return;
	tab.webview.stop?.();
	markLoading(tab, false);
});
newTabButton.addEventListener("click", () => createTab("about:blank"));
bookmarkButton.addEventListener("click", toggleBookmark);
historyButton.addEventListener("click", () => {
	urlInput.focus();
	suggestIndex = -1;
	renderSuggest("");
	suggestEl.hidden = false;
	const clear = document.createElement("button");
	clear.type = "button";
	clear.className = "suggest-item";
	clear.textContent = "清除历史…";
	clear.addEventListener("mousedown", (event) => {
		event.preventDefault();
		localStorage.removeItem(RECENT_KEY);
		suggestEl.hidden = true;
		setStatus("已清除历史");
	});
	suggestEl.append(clear);
});
zoomInButton.addEventListener("click", () => adjustZoom(0.1));
zoomOutButton.addEventListener("click", () => adjustZoom(-0.1));
findNext.addEventListener("click", () => runFind(true));
findPrev.addEventListener("click", () => runFind(false));
findClose.addEventListener("click", closeFind);
findInput.addEventListener("keydown", (event) => {
	if (event.key === "Enter") {
		event.preventDefault();
		runFind(!event.shiftKey);
	}
	if (event.key === "Escape") closeFind();
});

window.addEventListener("keydown", (event) => {
	if (!isMeta(event)) return;
	const key = event.key.toLowerCase();
	if (key === "l") {
		event.preventDefault();
		if (document.body.classList.contains("kui-chrome-live")) {
			document.body.classList.add("kui-edit-url");
		}
		urlInput.focus();
		urlInput.select();
	} else if (key === "t") {
		event.preventDefault();
		if (event.shiftKey) {
			createTab("about:blank", { private: true });
			setStatus("已打开隐私标签");
		} else {
			createTab("about:blank");
		}
	} else if (key === "w") {
		event.preventDefault();
		closeTab(activeId);
	} else if (key === "r") {
		event.preventDefault();
		reloadButton.click();
	} else if (key === "f") {
		event.preventDefault();
		openFind();
	} else if (key === "d") {
		event.preventDefault();
		toggleBookmark();
	} else if (key === "=" || key === "+") {
		event.preventDefault();
		adjustZoom(0.1);
	} else if (key === "-") {
		event.preventDefault();
		adjustZoom(-0.1);
	} else if (key === "0") {
		event.preventDefault();
		const tab = activeTab();
		if (tab) {
			tab.zoom = 1;
			tab.webview.setPageZoom?.(1);
			setStatus("缩放 100%");
		}
	} else if (event.key === "[") {
		event.preventDefault();
		backButton.click();
	} else if (event.key === "]") {
		event.preventDefault();
		forwardButton.click();
	} else if (key === "i" && event.altKey) {
		event.preventDefault();
		const tab = activeTab();
		if (!tab) return;
		if (typeof tab.webview.toggleDevTools === "function") {
			tab.webview.toggleDevTools();
			setStatus("已切换开发者工具");
		} else if (typeof tab.webview.openDevTools === "function") {
			tab.webview.openDevTools();
			setStatus("已打开开发者工具");
		} else {
			setStatus("当前运行时不支持开发者工具开关");
		}
	}
});

function saveSession() {
	const urls = tabs.map((t) => t.url);
	const active = activeTab()?.url ?? urls[0] ?? "";
	localStorage.setItem(
		SESSION_KEY,
		JSON.stringify({ urls, active, at: Date.now() }),
	);
}

function restoreSession(): boolean {
	if (location.hash.replace(/^#/, "").trim()) {
		return false;
	}
	try {
		const raw = localStorage.getItem(SESSION_KEY);
		if (!raw) return false;
		const parsed = JSON.parse(raw) as {
			urls?: unknown;
			active?: unknown;
		};
		const urls = Array.isArray(parsed.urls)
			? parsed.urls.filter((u): u is string => typeof u === "string")
			: [];
		if (urls.length === 0) return false;
		for (const url of urls) {
			createTab(url);
		}
		const active =
			typeof parsed.active === "string" ? parsed.active : urls[0];
		const match = tabs.find((t) => t.url === active);
		if (match) activateTab(match.id);
		return true;
	} catch {
		return false;
	}
}

window.addEventListener("beforeunload", saveSession);
window.setInterval(saveSession, 5000);

renderBookmarks();
if (!restoreSession()) {
	createTab(initialUrl());
}

/** Phase D/D2 bridge: iframe KUI chrome → parent companion APIs. */
(
	window as unknown as {
		__kstudioBrowser?: Record<string, (...args: string[]) => void>;
	}
).__kstudioBrowser = {
	go: (url: string) => {
		urlInput.value = url;
		navigateActive();
	},
	back: () => backButton.click(),
	forward: () => forwardButton.click(),
	reload: () => reloadButton.click(),
	stop: () => stopButton.click(),
	newTab: () => createTab("about:blank"),
	bookmark: () => toggleBookmark(),
	selectTab: (id: string) => activateTab(Number(id)),
	closeTab: (id: string) => closeTab(Number(id)),
	openBookmark: (url: string) => {
		urlInput.value = url;
		navigateActive();
	},
	focusOmnibox: () => {
		document.body.classList.add("kui-edit-url");
		urlInput.focus();
		urlInput.select();
	},
	find: () => {
		openFind();
	},
	kuiReady: (version: string) => {
		document.body.classList.add("kui-chrome-live");
		setStatus(`KUI chrome ${version} live`);
		pushChromeState();
	},
};

const kuiFrame = document.querySelector<HTMLIFrameElement>("#kui-chrome-frame");
if (kuiFrame) {
	const seed = encodeURIComponent(initialUrl());
	kuiFrame.src = `kui-chrome.html?url=${seed}`;
}

// Fallback: if the iframe host never reports ready, keep HTML chrome visible.
window.setTimeout(() => {
	if (!document.body.classList.contains("kui-chrome-live")) {
		setStatus("KUI chrome host pending — using HTML shell");
	}
}, 4000);
