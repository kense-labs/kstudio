import type { ElectrobunConfig } from "electrobun";

export default {
	app: {
		name: "KStudio Browser",
		identifier: "dev.kense.kstudio-browser",
		version: "0.1.0",
	},
	build: {
		mainProcess: "bun",
		bun: {
			entrypoint: "src/bun/index.ts",
		},
		views: {
			mainview: {
				entrypoint: "src/mainview/index.ts",
			},
		},
		copy: {
			"src/mainview/index.html": "views/mainview/index.html",
			"src/mainview/index.css": "views/mainview/index.css",
			"src/mainview/kui-chrome.html": "views/mainview/kui-chrome.html",
			// Optional KUI WASM chrome (from scripts/build-browser-kui.sh)
			"src/mainview/kui-pkg/kstudio_browser_kui.js":
				"views/mainview/kui-pkg/kstudio_browser_kui.js",
			"src/mainview/kui-pkg/kstudio_browser_kui_bg.wasm":
				"views/mainview/kui-pkg/kstudio_browser_kui_bg.wasm",
		},
		mac: {
			bundleCEF: false,
		},
		linux: {
			bundleCEF: false,
		},
		win: {
			bundleCEF: false,
		},
	},
} satisfies ElectrobunConfig;
