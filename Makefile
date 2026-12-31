export PATH := $(PATH):/opt/homebrew/bin:$(HOME)/.local/bin
K ?= k
PYTHON ?= python3

TEST_NAMES := $(basename $(notdir $(wildcard tests/*.k)))
TEST_BINS := $(addprefix build/,$(TEST_NAMES))
INPUTS := k.kcl k.lock kstudio.k $(shell find src assets -type f)
ISOLATE := $(PYTHON) -B scripts/run_isolated.py
.PHONY: test-font-theme test-icon-theme verify-modules parity parity-report parity-batches release-gate visual-gate test-integrity p0-data-integrity test-binaries test-isolated desktop-e2e bench lock check verify layers build host-build app package platform-audit win32-source-audit run smoke test bombadil kense-os-native-graphics kense-os-build kense-os-window-e2e rust-visual-gate clean

lock:
	$(K) lock

layers:
	$(PYTHON) scripts/check_layers.py
	$(PYTHON) -B scripts/check_settings.py

parity:
	$(PYTHON) -B scripts/check_parity.py

parity-report:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/check_parity.py --report build/audit/parity-report.json

parity-batches:
	$(PYTHON) -B scripts/parity_batches.py --report build/audit/parity-batches.json --markdown build/audit/parity-batches.md

release-gate:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/check_parity.py --require-complete --report build/audit/parity-report.json

kense-os-build:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/build_kense_os.py > build/audit/kense-os-kstudio-wayland-build.log 2>&1 || { tail -40 build/audit/kense-os-kstudio-wayland-build.log; exit 1; }

kense-os-window-e2e:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/kense_os_kstudio_wayland_e2e.py > build/audit/kense-os-kstudio-wayland-window-e2e.log 2>&1 || { tail -25 build/audit/kense-os-kstudio-wayland-window-e2e.log; exit 1; }

kense-os-native-graphics:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/check_kense_os_native_graphics.py build/audit/kense-os-native-graphics-current.json > build/audit/kense-os-native-graphics-current.log || { cat build/audit/kense-os-native-graphics-current.log; exit 1; }
	@cat build/audit/kense-os-native-graphics-current.log

rust-visual-gate: build
	$(PYTHON) -B scripts/check_rust_pixels.py

platform-audit:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/platform_matrix.py --project-root . --output build/audit/platform-matrix-current.json

win32-source-audit:
	@mkdir -p build/audit
	$(PYTHON) -B scripts/audit_win32_backend.py --project-root . --output build/audit/win32-backend-source-current.json

visual-gate:
	@test -n "$(VISUAL_BASELINE)" || { echo "VISUAL_BASELINE is required"; exit 2; }
	@test -n "$(VISUAL_CANDIDATE)" || { echo "VISUAL_CANDIDATE is required"; exit 2; }
	$(PYTHON) -B scripts/visual_regression.py --baseline "$(VISUAL_BASELINE)" --candidate "$(VISUAL_CANDIDATE)" --report build/audit/visual-regression.json

verify:
	@mkdir -p build/audit
	@$(K) --version > build/audit/native-verification.log
	@$(MAKE) verify-modules >> build/audit/native-verification.log 2>&1 || { tail -80 build/audit/native-verification.log; exit 1; }
	@grep -E '^(k v|.* verify .*--solver|stats:|summary:)' build/audit/native-verification.log
	$(PYTHON) -B scripts/test_proofs.py build/audit/native-verification.log

verify-modules:
	$(K) verify src/domain/kense_os_launch.k --no-cache --solver builtin --stats
	$(K) verify tests/kense_os_launch_test.k --only kense_os_launch:: --solver builtin --stats
	$(K) verify main.k --no-cache --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_svg:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_markup:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_labels:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_stroke:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_filters:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_css:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_refs:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_effects:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_blur:: --solver builtin --stats
	$(K) verify tests/icon_effects_test.k --only icon_assets:: --solver builtin --stats
	$(K) verify tests/icon_font_test.k --only icon_woff:: --solver builtin --stats
	$(K) verify tests/icon_font_test.k --only icon_glyph:: --solver builtin --stats
	$(K) verify tests/icon_font_test.k --only icon_font:: --solver builtin --stats
	$(K) verify tests/installed_icons_test.k --only icon_worker:: --solver builtin --stats
	$(K) verify tests/installed_icons_test.k --only installed_icons:: --solver builtin --stats
	$(K) verify tests/installed_icons_test.k --only file_icons:: --solver builtin --stats
	$(K) verify tests/language_glob_test.k --only language_glob:: --solver builtin --stats
	$(K) verify tests/first_line_test.k --only first_line:: --solver builtin --stats
	$(K) verify tests/first_line_rules_test.k --only first_line_rules:: --solver builtin --stats
	$(K) verify tests/first_line_builtin_test.k --only first_line_builtin:: --solver builtin --stats
	$(K) verify tests/profile_migration_test.k --only profile_migration:: --solver builtin --stats
	$(K) verify tests/platform_adapter_test.k --only platform_adapter:: --solver builtin --stats
	$(K) verify tests/workspace_roots_test.k --only workspace_roots:: --solver builtin --stats
	$(K) verify tests/workspace_roots_integration_test.k --only workspace_roots:: --solver builtin --stats
	$(K) verify tests/workspace_roots_integration_test.k --only app_controller::add_workspace_root --solver builtin --stats
	$(K) verify tests/workspace_roots_integration_test.k --only kense_storage::save_workspace_state --solver builtin --stats
	$(K) verify tests/editor_anchor_select_test.k --only text_buffer:: --solver builtin --stats
	$(K) verify tests/editor_bracket_matching_test.k --only text_buffer:: --solver builtin --stats
	$(K) verify tests/context_key_test.k --only context_key:: --solver builtin --stats
	$(K) verify tests/context_key_controller_test.k --only app_controller::eval_when_context --solver builtin --stats
	$(K) verify tests/configuration_registry_test.k --only configuration:: --solver builtin --stats
	$(K) verify tests/keybindings_export_test.k --only kense_storage:: --solver builtin --stats
	$(K) verify tests/named_layouts_test.k --only named_layouts:: --solver builtin --stats
	$(K) verify tests/file_languages_test.k --only file_languages:: --solver builtin --stats
	$(K) verify tests/association_settings_test.k --only kense_storage:: --solver builtin --stats
	$(K) verify tests/installed_icons_test.k --only ext_declarative:: --solver builtin --stats
	$(K) verify main.k --only icon_path:: --solver builtin --stats
	$(K) verify tests/installed_icons_test.k --only open_vsx:: --solver builtin --stats
	$(K) verify tests/installed_icons_test.k --only stdio_proc:: --solver builtin --stats
	$(K) verify main.k --only app_controller:: --solver builtin --stats
	$(K) verify tests/hot_exit_notice_test.k --only app_controller::tick_splash --solver builtin --stats
	$(K) verify main.k --only ide_editor:: --solver builtin --stats
	$(K) verify main.k --only ide_sidebar:: --solver builtin --stats
	$(K) verify main.k --only ide_view:: --solver builtin --stats
	$(K) verify tests/explorer_safety_test.k --only local_fs:: --solver builtin --stats
	$(K) verify tests/terminal_find_test.k --only terminal_pty:: --solver builtin --stats
	$(K) verify tests/worker_transport_e2e_test.k --only async_worker:: --solver builtin --stats
	$(K) verify tests/worker_transport_e2e_test.k --only exthost_bridge:: --solver builtin --stats
	$(K) verify src/domain/workspace_policy.k --solver builtin --stats
	$(K) verify tests/document_safety_test.k --only document_store:: --solver builtin --stats
	$(K) verify tests/safe_edit_e2e_test.k --only k_tools:: --solver builtin --stats
	$(K) verify tests/git_integrity_test.k --only git_ops:: --solver builtin --stats
	$(K) verify tests/workspace_safety_test.k --solver builtin --stats
	$(K) verify tests/profile_path_test.k --solver builtin --stats
	$(K) verify tests/format_save_e2e_test.k --solver builtin --stats
	$(K) verify src/domain/workspace.k --solver builtin --stats
	$(K) verify src/domain/ide_state.k --solver builtin --stats
	$(K) verify tests/snippet_test.k --only snippet:: --solver builtin --stats
	$(K) verify src/domain/syntax_lexer.k --solver builtin --stats
	$(K) verify src/domain/release_info.k --solver builtin --stats
	$(K) verify src/domain/text_buffer.k --solver builtin --stats
	$(K) verify src/domain/skills_catalog.k --solver builtin --stats
	$(K) verify src/domain/lsp_protocol.k --solver builtin --stats
	$(K) verify src/domain/debug_state.k --solver builtin --stats
	$(K) verify src/domain/agent_state.k --solver builtin --stats
	$(K) verify src/domain/ext_model.k --solver builtin --stats
	$(K) verify src/domain/bombadil_ltl.k --solver builtin --stats
	$(K) verify src/domain/webview_state.k --solver builtin --stats
	$(K) verify src/domain/editor_grid.k --solver builtin --stats
	$(K) verify src/domain/testing_state.k --solver builtin --stats
	$(K) verify src/domain/context_key.k --solver builtin --stats

check: layers parity verify
	$(K) check --locked --offline main.k
	@set -e; for name in $(TEST_NAMES); do echo "Checking $$name"; $(K) check --locked --offline tests/$$name.k; done

build/kstudio: main.k $(INPUTS)
	@mkdir -p build
	$(K) build --locked main.k -O2 -o $@

$(TEST_BINS): build/%: tests/%.k $(INPUTS)
	@mkdir -p build
	$(K) build --locked --offline $< -o $@

build: build/kstudio

host-build:
	$(PYTHON) -B scripts/build_host.py

app: build
	$(PYTHON) packaging/package.py

package: app

run: app
	$(PYTHON) packaging/launch.py

smoke: build
	$(ISOLATE) ./build/kstudio --smoke build/smoke --zh

bench: build
	$(ISOLATE) ./build/kstudio --bench

test-binaries: $(TEST_BINS)

test-isolated: test-binaries
	@set -e; for test in $(TEST_BINS); do echo "Running $$test"; $(ISOLATE) ./$$test; done

test-integrity: build/platform_adapter_test build/profile_migration_test build/first_line_test build/first_line_rules_test build/first_line_builtin_test build/file_languages_test build/association_settings_test build/language_glob_test build/icon_font_test build/icon_woff_test build/icon_glyph_test build/icon_artwork_test build/icon_blend_test build/icon_labels_test build/icon_filters_test build/icon_worker_test build/icon_path_test build/icon_assets_test build/icon_css_test build/icon_refs_test build/icon_effects_test build/icon_blur_test build/installed_icons_test build/file_icons_test build/material_images_test build/editor_roundtrip_test build/file_identity_test build/workspace_query_test build/explorer_tree_test build/explorer_safety_test build/task_isolation_test build/terminal_find_test build/trash_e2e_test build/integrity_test build/document_safety_test build/safe_edit_e2e_test build/workspace_worker_test build/git_integrity_test build/workspace_safety_test build/trust_controller_test build/profile_path_test build/worker_transport_e2e_test build/format_save_e2e_test build/dap_worker_e2e_test build/named_layout_persistence_test build/preference_profiles_test build/preferences_scope_test build/editor_workflow_hardening_e2e_test
	@set -e; for test in $^; do $(ISOLATE) ./$$test; done

# Focused P0 data-integrity gate. Keep this small enough for every change to
# run locally while covering the editor transaction, workspace persistence and
# replacement rollback paths end to end.
p0-data-integrity: build/integrity_test build/document_safety_test build/workspace_safety_test
	@set -e; for test in $^; do echo "Running $$test"; $(ISOLATE) ./$$test; done

test-font-theme: build/icon_font_test
	$(PYTHON) -B scripts/check_font_theme.py "$(VSIX)"

test-icon-theme: build/icon_assets_test build/installed_icons_test build/icon_artwork_test build/icon_blend_test build/icon_filters_test
	$(PYTHON) -B scripts/check_icon_theme.py "$(VSIX)"

test: check test-isolated

.PHONY: test-interface-zoom
test-interface-zoom: app
	$(PYTHON) -B scripts/check_interface_zoom.py

desktop-e2e: test-interface-zoom
	$(PYTHON) -B scripts/agent_desktop_ax_e2e.py --headless
	$(PYTHON) -B scripts/agent_desktop_ax_e2e.py --visible-ax

bombadil: check build/bombadil_e2e_test
	KSTUDIO_LIVE_OPENVSX=1 $(ISOLATE) ./build/bombadil_e2e_test

clean:
	rm -rf build

.PHONY: bombadil-workbench
bombadil-workbench: build/ui_e2e_every_component_test
	@mkdir -p build/audit
	bombadil external test --time-limit 120s --exit-on-violation --output-path build/audit/bombadil-workbench.bin --output-path-overwrite --specification assets/bombadil/workbench.spec.ts -- $(PYTHON) -B scripts/bombadil_workbench.py
