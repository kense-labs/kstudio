import { ApplicationMenu, BrowserWindow } from "electrobun/main";

/** Normalize a CLI/user URL: reject dangerous schemes, default to https. */
export function normalizeUrl(raw: string): string | null {
	const value = raw.trim();
	if (!value) return null;
	const withScheme = /^[a-z][a-z0-9+.-]*:/i.test(value)
		? value
		: `https://${value}`;
	let parsed: URL;
	try {
		parsed = new URL(withScheme);
	} catch {
		return null;
	}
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
}

function startUrlFromArgv(argv: string[]): string {
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i];
		if (!arg) continue;
		if (arg === "--url" && argv[i + 1]) {
			return normalizeUrl(argv[i + 1]) ?? "https://example.com";
		}
		if (arg.startsWith("--url=")) {
			return normalizeUrl(arg.slice("--url=".length)) ?? "https://example.com";
		}
	}
	return "https://example.com";
}

ApplicationMenu.setApplicationMenu([
	{
		label: "App",
		submenu: [{ role: "quit" }],
	},
	{
		label: "Edit",
		submenu: [
			{ role: "undo" },
			{ role: "redo" },
			{ type: "separator" },
			{ role: "cut" },
			{ role: "copy" },
			{ role: "paste" },
			{ role: "selectAll" },
		],
	},
	{
		label: "View",
		submenu: [
			{ role: "reload" },
			{ role: "forceReload" },
			{ type: "separator" },
			{ role: "toggleDevTools" },
			{ type: "separator" },
			{ role: "resetZoom" },
			{ role: "zoomIn" },
			{ role: "zoomOut" },
		],
	},
	{
		label: "Window",
		submenu: [{ role: "minimize" }, { role: "close" }],
	},
]);

const startUrl = startUrlFromArgv(process.argv.slice(2));
const hostUrl = `views://mainview/index.html#${encodeURIComponent(startUrl)}`;

const win = new BrowserWindow({
	title: "KStudio Browser",
	url: hostUrl,
	frame: {
		width: 1100,
		height: 760,
	},
});

void win;
