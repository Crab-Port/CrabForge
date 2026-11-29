/* CrabForge site interactions: theme toggle, workbench, UI mocks, CLI filter, clipboard */

(function () {
  "use strict";

  const THEME_KEY = "crabforge-theme";
  const mqlLight = window.matchMedia("(prefers-color-scheme: light)");
  const mqlReduced = window.matchMedia("(prefers-reduced-motion: reduce)");
  const viewports = [];
  let jellyHero = null;

  function announce(msg) {
    const region = document.getElementById("live-region");
    if (!region) return;
    region.textContent = "";
    window.setTimeout(() => {
      region.textContent = msg;
    }, 20);
  }

  // ---- Theme Toggle (Dark default, respects prefers-color-scheme) ----
  function getEffectiveTheme() {
    const explicit = document.documentElement.getAttribute("data-theme");
    if (explicit === "dark" || explicit === "light") return explicit;
    return mqlLight.matches ? "light" : "dark";
  }

  function updateThemeButtons() {
    const current = getEffectiveTheme();
    const next = current === "dark" ? "light" : "dark";
    document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
      btn.setAttribute("aria-label", `Switch to ${next} theme`);
      btn.setAttribute("title", `Switch to ${next} theme`);
      btn.setAttribute("aria-pressed", current === "light" ? "true" : "false");
      const sun = btn.querySelector("[data-icon-sun]");
      const moon = btn.querySelector("[data-icon-moon]");
      if (sun) sun.style.display = current === "dark" ? "block" : "none";
      if (moon) moon.style.display = current === "light" ? "block" : "none";
    });
    viewports.forEach((vp) => vp.renderOnce());
    if (window.CrabGuiWidgets && typeof window.CrabGuiWidgets.redrawAll === "function") {
      window.CrabGuiWidgets.redrawAll();
    }
    if (jellyHero) jellyHero.renderOnce(0);
    document.querySelectorAll("[data-waveform]").forEach((el) => {
      if (typeof el._redraw === "function") el._redraw();
    });
  }

  function toggleTheme() {
    const next = getEffectiveTheme() === "dark" ? "light" : "dark";
    document.documentElement.setAttribute("data-theme", next);
    try {
      window.localStorage.setItem(THEME_KEY, next);
    } catch (_e) {
      // Ignore storage restrictions
    }
    updateThemeButtons();
    if (!mqlReduced.matches) {
      document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
        btn.classList.remove("is-theme-spin");
        void btn.offsetWidth;
        btn.classList.add("is-theme-spin");
      });
    }
    announce(`Switched to ${next} theme`);
  }

  function bindThemeButton(btn) {
    if (!btn || btn.dataset.themeBound === "1") return;
    btn.dataset.themeBound = "1";
    btn.addEventListener("click", toggleTheme);
    updateThemeButtons();
  }

  window.CrabTheme = {
    toggle: toggleTheme,
    sync: updateThemeButtons,
    bind: bindThemeButton,
  };

  function initTheme() {
    let saved = null;
    try {
      saved = window.localStorage.getItem(THEME_KEY);
    } catch (_e) {
      saved = null;
    }
    if (saved === "dark" || saved === "light") {
      document.documentElement.setAttribute("data-theme", saved);
    }

    document.querySelectorAll("[data-theme-toggle]").forEach(bindThemeButton);

    mqlLight.addEventListener("change", () => {
      if (!document.documentElement.getAttribute("data-theme")) {
        updateThemeButtons();
      }
    });

    updateThemeButtons();
  }

  // ---- Mobile Menu Drawer ----
  function initMobileMenu() {
    const toggle = document.querySelector("[data-menu-toggle]");
    const drawer = document.querySelector("[data-mobile-nav]");
    if (!toggle || !drawer) return;

    function setOpen(open) {
      drawer.classList.toggle("is-open", open);
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
      const openIcon = toggle.querySelector("[data-icon-menu]");
      const closeIcon = toggle.querySelector("[data-icon-close]");
      if (openIcon) openIcon.style.display = open ? "none" : "block";
      if (closeIcon) closeIcon.style.display = open ? "block" : "none";
    }

    toggle.addEventListener("click", () => {
      setOpen(!drawer.classList.contains("is-open"));
    });

    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape" && drawer.classList.contains("is-open")) {
        setOpen(false);
        toggle.focus();
      }
    });

    drawer.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => setOpen(false));
    });
  }

  // ---- Clipboard Copy ----
  function initCopyButtons() {
    document.querySelectorAll("[data-copy-target], [data-copy-text]").forEach((btn) => {
      btn.addEventListener("click", async () => {
        let text = btn.getAttribute("data-copy-text") || "";
        const targetId = btn.getAttribute("data-copy-target");
        if (targetId) {
          const el = document.getElementById(targetId);
          if (el) text = el.textContent.trim();
        }
        if (!text) return;

        let ok = false;
        try {
          if (navigator.clipboard && navigator.clipboard.writeText) {
            await navigator.clipboard.writeText(text);
            ok = true;
          }
        } catch (_e) {
          ok = false;
        }
        if (!ok) {
          const ta = document.createElement("textarea");
          ta.value = text;
          ta.setAttribute("readonly", "");
          ta.style.position = "fixed";
          ta.style.opacity = "0";
          document.body.appendChild(ta);
          ta.select();
          try {
            ok = document.execCommand("copy");
          } catch (_e) {
            ok = false;
          }
          document.body.removeChild(ta);
        }

        if (ok) {
          const labelEl = btn.querySelector("[data-copy-label]");
          const orig = labelEl ? labelEl.textContent : btn.textContent;
          if (labelEl) labelEl.textContent = "Copied";
          else btn.textContent = "Copied";
          btn.classList.remove("is-copied");
          void btn.offsetWidth;
          btn.classList.add("is-copied");
          announce("Copied to clipboard");
          window.setTimeout(() => {
            if (labelEl) labelEl.textContent = orig;
            else btn.textContent = orig;
            btn.classList.remove("is-copied");
          }, 1600);
        }
      });
    });
  }

  // ---- Procedural TTPF Calibration Tile Renderer (zero game assets) ----
  function drawCalibrationTexture(canvas, channel) {
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const s = 128;
    canvas.width = s;
    canvas.height = s;
    const img = ctx.createImageData(s, s);
    const data = img.data;

    for (let y = 0; y < s; y++) {
      for (let x = 0; x < s; x++) {
        const idx = (y * s + x) * 4;
        const u = x / (s - 1);
        const v = y / (s - 1);
        const dx = u - 0.5;
        const dy = v - 0.5;
        const dist = Math.hypot(dx, dy);

        // Transparent corner cutouts so checkerboard shows alpha channel cleanly
        const inCutout = dist > 0.48 && (Math.abs(dx) > 0.36 || Math.abs(dy) > 0.36);
        let a = inCutout ? 0 : 255;

        // Neutral geometric grid & calibration rings + color channel bars
        let r = 38;
        let g = 40;
        let b = 46;

        const gridLine = x % 16 === 0 || y % 16 === 0;
        if (gridLine) {
          r = 72;
          g = 76;
          b = 88;
        }

        // Concentric ring in amber-gold
        if (Math.abs(dist - 0.34) < 0.024) {
          r = 224;
          g = 176;
          b = 80;
        } else if (Math.abs(dist - 0.18) < 0.02) {
          r = 59;
          g = 130;
          b = 246;
        }

        // Channel test bars in bottom third
        if (y >= 92 && y <= 108 && x >= 18 && x < 110) {
          const t = (x - 18) / 92;
          if (t < 0.33) {
            r = 220;
            g = 68;
            b = 68;
          } else if (t < 0.66) {
            r = 62;
            g = 190;
            b = 115;
          } else {
            r = 59;
            g = 130;
            b = 246;
          }
        }

        // Soft alpha gradient strip in top band
        if (y >= 18 && y <= 32 && x >= 18 && x < 110) {
          const t = (x - 18) / 92;
          r = 224;
          g = 176;
          b = 80;
          a = Math.round(t * 255);
        }

        // Apply RGBA channel isolation
        if (channel === "r") {
          data[idx] = r;
          data[idx + 1] = 0;
          data[idx + 2] = 0;
          data[idx + 3] = 255;
        } else if (channel === "g") {
          data[idx] = 0;
          data[idx + 1] = g;
          data[idx + 2] = 0;
          data[idx + 3] = 255;
        } else if (channel === "b") {
          data[idx] = 0;
          data[idx + 1] = 0;
          data[idx + 2] = b;
          data[idx + 3] = 255;
        } else if (channel === "a") {
          data[idx] = a;
          data[idx + 1] = a;
          data[idx + 2] = a;
          data[idx + 3] = 255;
        } else {
          data[idx] = r;
          data[idx + 1] = g;
          data[idx + 2] = b;
          data[idx + 3] = a;
        }
      }
    }
    ctx.putImageData(img, 0, 0);
  }

  function initTextureInspectors() {
    document.querySelectorAll("[data-tex-inspector]").forEach((root) => {
      const canvas = root.querySelector("[data-tex-canvas]");
      if (!canvas) return;
      let channel = "rgb";
      let zoom = 1;

      function render() {
        drawCalibrationTexture(canvas, channel);
        canvas.style.transform = `scale(${zoom})`;
      }

      root.querySelectorAll("[data-tex-channel]").forEach((btn) => {
        btn.addEventListener("click", () => {
          channel = btn.getAttribute("data-tex-channel") || "rgb";
          root.querySelectorAll("[data-tex-channel]").forEach((b) => {
            b.setAttribute("aria-pressed", b === btn ? "true" : "false");
          });
          render();
        });
      });

      root.querySelectorAll("[data-tex-zoom]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const val = btn.getAttribute("data-tex-zoom");
          if (val === "fit") zoom = 1;
          else if (val === "in") zoom = Math.min(2.5, Number((zoom + 0.5).toFixed(2)));
          else if (val === "out") zoom = Math.max(0.5, Number((zoom - 0.5).toFixed(2)));
          render();
        });
      });

      canvas.addEventListener("dblclick", () => {
        zoom = 1;
        render();
      });

      render();
    });
  }

  // ---- Full-Viewport WebGPU Jelly "Crab Forge" Hero ----
  function initJellyHero() {
    const canvas = document.querySelector("[data-jelly-canvas]");
    if (!canvas || typeof window.CrabJellyHero !== "function") return;

    const backendEl = document.querySelector("[data-jelly-backend]");
    const pauseBtn = document.querySelector("[data-jelly-pause]");

    jellyHero = new window.CrabJellyHero(canvas, {
      onBackend(b) {
        if (backendEl) {
          backendEl.textContent =
            b === "webgpu" ? "WebGPU Compute" : b === "webgl2" ? "WebGL2" : "Canvas 2D";
        }
      },
      onPausedChange(paused) {
        if (pauseBtn) {
          pauseBtn.setAttribute("aria-pressed", paused ? "true" : "false");
          pauseBtn.textContent = paused ? "Resume" : "Pause";
        }
      },
    });

    if (pauseBtn) {
      pauseBtn.setAttribute("aria-pressed", jellyHero.paused ? "true" : "false");
      pauseBtn.textContent = jellyHero.paused ? "Resume" : "Pause";
      pauseBtn.addEventListener("click", () => {
        jellyHero.setPaused(!jellyHero.paused);
      });
    }
  }

  // ---- Home Hero Workbench ----
  function initHomeWorkbench() {
    const wb = document.querySelector("[data-workbench]");
    if (!wb || typeof window.CrabViewport !== "function") return;

    const canvas = wb.querySelector("[data-wb-canvas]");
    const texPanel = wb.querySelector("[data-wb-tex]");
    const audioPanel = wb.querySelector("[data-wb-audio]");
    const radioPanel = wb.querySelector("[data-wb-radio]");
    const favPanel = wb.querySelector("[data-wb-favorites]");
    const submeshPanel = wb.querySelector("[data-wb-subpanel]");
    const submeshContainer = wb.querySelector("[data-wb-submeshes]");
    const statusText = wb.querySelector("[data-wb-status]");
    const backendText = wb.querySelector("[data-wb-backend]");
    const spinBtn = wb.querySelector("[data-wb-spin]");
    const wireBtn = wb.querySelector("[data-wb-wireframe]");
    const view3dControls = wb.querySelector("[data-wb-3d-controls]");

    let activeAsset = "prop_bench_01";
    const vp = new window.CrabViewport(canvas, {
      mesh: activeAsset,
      mode: "shaded",
      onBackend(b) {
        if (backendText) {
          backendText.textContent =
            b === "webgpu" ? "Renderer: WebGPU" : b === "webgl2" ? "Renderer: WebGL2" : "Renderer: Canvas 2D";
        }
      },
      onStateChange(inst) {
        if (spinBtn) {
          spinBtn.setAttribute("aria-pressed", inst.autoSpin ? "true" : "false");
          const lbl = spinBtn.querySelector("[data-spin-label]");
          if (lbl) lbl.textContent = inst.autoSpin ? "Pause" : "Spin";
        }
        if (wireBtn) {
          wireBtn.setAttribute("aria-pressed", inst.mode === "wireframe" ? "true" : "false");
        }
      },
    });
    viewports.push(vp);

    function rebuildSubmeshes(meshId) {
      if (!submeshContainer) return;
      const mesh = window.CRAB_MESHES && window.CRAB_MESHES[meshId];
      submeshContainer.innerHTML = "";
      if (!mesh) {
        if (submeshPanel) submeshPanel.hidden = true;
        return;
      }
      if (submeshPanel) submeshPanel.hidden = false;
      mesh.groups.forEach((g) => {
        const label = document.createElement("label");
        label.className = "wb-check";
        const cb = document.createElement("input");
        cb.type = "checkbox";
        cb.checked = true;
        cb.addEventListener("change", () => {
          vp.setGroupVisible(g.id, cb.checked);
        });
        const txt = document.createElement("span");
        txt.textContent = g.label;
        label.appendChild(cb);
        label.appendChild(txt);
        submeshContainer.appendChild(label);
      });
    }

    function setActiveTabUI(modeTab) {
      wb.querySelectorAll("[data-wb-tab]").forEach((t) => {
        t.setAttribute("aria-selected", t.getAttribute("data-wb-tab") === modeTab ? "true" : "false");
      });
    }

    function showPanel(kind) {
      const show3d = kind === "3d";
      if (vp.canvas) vp.canvas.hidden = !show3d;
      if (texPanel) texPanel.hidden = kind !== "tex";
      if (audioPanel) audioPanel.hidden = kind !== "audio";
      if (radioPanel) radioPanel.hidden = kind !== "radio";
      if (favPanel) favPanel.hidden = kind !== "favorites";
      if (view3dControls) view3dControls.hidden = !show3d;
      if (kind === "audio" && audioPanel) {
        const wf = audioPanel.querySelector("[data-waveform]");
        if (wf && typeof wf._redraw === "function") {
          window.requestAnimationFrame(() => wf._redraw());
        }
      }
    }

    function selectAsset(assetId, modeTab) {
      activeAsset = assetId;
      wb.querySelectorAll("[data-wb-asset]").forEach((btn) => {
        btn.setAttribute("aria-selected", btn.getAttribute("data-wb-asset") === assetId ? "true" : "false");
      });
      if (modeTab) setActiveTabUI(modeTab);

      if (assetId === "texture_0a1b2c") {
        showPanel("tex");
        rebuildSubmeshes(null);
        if (statusText) statusText.textContent = "texture_0a1b2c | TTPF channel inspection";
        return;
      }

      if (assetId === "audio_bank_01") {
        showPanel("audio");
        rebuildSubmeshes(null);
        if (statusText) statusText.textContent = "audio_bank_01.awc | Click or drag waveform to scrub";
        return;
      }

      showPanel("3d");
      vp.setMesh(assetId);
      vp._resize();
      if (statusText) statusText.textContent = `${assetId} | Drag or arrow keys to orbit`;
      rebuildSubmeshes(assetId);
    }

    wb.querySelectorAll("[data-wb-asset]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const asset = btn.getAttribute("data-wb-asset");
        const tab = btn.getAttribute("data-asset-tab") || "explorer";
        selectAsset(asset, tab);
      });
    });

    wb.querySelectorAll("[data-wb-tab]").forEach((tab) => {
      tab.addEventListener("click", () => {
        const tabName = tab.getAttribute("data-wb-tab");
        if (tabName === "explorer") {
          selectAsset("prop_bench_01", "explorer");
        } else if (tabName === "world") {
          selectAsset("block_grid_01", "world");
        } else if (tabName === "peds") {
          selectAsset("rig_mannequin_01", "peds");
        } else if (tabName === "audio") {
          selectAsset("audio_bank_01", "audio");
        } else if (tabName === "radio") {
          setActiveTabUI("radio");
          showPanel("radio");
          rebuildSubmeshes(null);
          if (statusText) statusText.textContent = "Radio | Click column headers to sort station tracks";
        } else if (tabName === "favorites") {
          setActiveTabUI("favorites");
          showPanel("favorites");
          rebuildSubmeshes(null);
          if (statusText) statusText.textContent = "Favorites | Click any starred item to open it";
        }
      });
    });

    // Clicking a favorite row opens that asset cleanly
    wb.querySelectorAll("[data-wb-fav-open]").forEach((row) => {
      const openFav = () => {
        const asset = row.getAttribute("data-wb-fav-open");
        const tab = row.getAttribute("data-wb-fav-tab") || "explorer";
        selectAsset(asset, tab);
      };
      row.addEventListener("click", openFav);
      row.addEventListener("keydown", (e) => {
        if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          openFav();
        }
      });
    });

    if (wireBtn) {
      wireBtn.addEventListener("click", () => {
        const nextWire = vp.mode !== "wireframe";
        vp.setMode(nextWire ? "wireframe" : "shaded");
      });
    }

    if (spinBtn) {
      spinBtn.setAttribute("aria-pressed", vp.autoSpin ? "true" : "false");
      const lbl = spinBtn.querySelector("[data-spin-label]");
      if (lbl) lbl.textContent = vp.autoSpin ? "Pause" : "Spin";
      spinBtn.addEventListener("click", () => {
        vp.setAutoSpin(!vp.autoSpin);
      });
    }

    const zoomIn = wb.querySelector("[data-wb-zoom-in]");
    const zoomOut = wb.querySelector("[data-wb-zoom-out]");
    const resetBtn = wb.querySelector("[data-wb-reset]");
    if (zoomIn) zoomIn.addEventListener("click", () => vp.zoomBy(-0.55));
    if (zoomOut) zoomOut.addEventListener("click", () => vp.zoomBy(0.55));
    if (resetBtn) resetBtn.addEventListener("click", () => vp.resetCamera());

    rebuildSubmeshes(activeAsset);
  }

  // ---- Features Page: World & Peds Interactive Viewports ----
  function initFeatureViewports() {
    const worldCanvas = document.querySelector("[data-world-canvas]");
    if (worldCanvas && typeof window.CrabViewport === "function") {
      const worldRoot = worldCanvas.closest("[data-world-mock]");
      const backendLabel = worldRoot && worldRoot.querySelector("[data-world-backend]");
      const vp = new window.CrabViewport(worldCanvas, {
        mesh: "block_grid_01",
        mode: "shaded",
        timeOfDay: "day",
        showWater: true,
        onBackend(b) {
          if (backendLabel) {
            backendLabel.textContent = b === "webgpu" ? "WebGPU" : b === "webgl2" ? "WebGL2" : "Canvas 2D";
          }
        },
      });
      viewports.push(vp);

      if (worldRoot) {
        worldRoot.querySelectorAll("[data-tod]").forEach((btn) => {
          btn.addEventListener("click", () => {
            const tod = btn.getAttribute("data-tod");
            vp.setTimeOfDay(tod);
            worldRoot.querySelectorAll("[data-tod]").forEach((b) => {
              b.setAttribute("aria-pressed", b === btn ? "true" : "false");
            });
          });
        });

        const waterCb = worldRoot.querySelector("[data-water-toggle]");
        if (waterCb) {
          waterCb.addEventListener("change", () => vp.setShowWater(waterCb.checked));
        }

        const spinBtn = worldRoot.querySelector("[data-world-spin]");
        if (spinBtn) {
          spinBtn.setAttribute("aria-pressed", vp.autoSpin ? "true" : "false");
          spinBtn.textContent = vp.autoSpin ? "Pause" : "Spin";
          spinBtn.addEventListener("click", () => {
            vp.setAutoSpin(!vp.autoSpin);
            spinBtn.setAttribute("aria-pressed", vp.autoSpin ? "true" : "false");
            spinBtn.textContent = vp.autoSpin ? "Pause" : "Spin";
          });
        }
      }
    }

    const pedsCanvas = document.querySelector("[data-peds-canvas]");
    if (pedsCanvas && typeof window.CrabViewport === "function") {
      const pedsRoot = pedsCanvas.closest("[data-peds-mock]");
      const vp = new window.CrabViewport(pedsCanvas, {
        mesh: "rig_mannequin_01",
        mode: "shaded",
      });
      viewports.push(vp);

      if (pedsRoot) {
        pedsRoot.querySelectorAll("[data-ped-part]").forEach((cb) => {
          cb.addEventListener("change", () => {
            const idx = Number(cb.getAttribute("data-ped-part"));
            vp.setGroupVisible(idx, cb.checked);
          });
        });
        const pedWire = pedsRoot.querySelector("[data-ped-wireframe]");
        if (pedWire) {
          pedWire.addEventListener("click", () => {
            const nextWire = vp.mode !== "wireframe";
            vp.setMode(nextWire ? "wireframe" : "shaded");
            pedWire.setAttribute("aria-pressed", nextWire ? "true" : "false");
          });
        }
      }
    }

    const viewerCanvas = document.querySelector("[data-viewer-canvas]");
    if (viewerCanvas && typeof window.CrabViewport === "function") {
      const viewerRoot = viewerCanvas.closest("[data-viewer-mock]");
      const nameEl = viewerRoot && viewerRoot.querySelector("[data-viewer-name]");
      const models = ["prop_lantern_02", "prop_bench_01"];
      let idx = 0;
      const vp = new window.CrabViewport(viewerCanvas, {
        mesh: models[idx],
        mode: "shaded",
      });
      viewports.push(vp);

      if (viewerRoot) {
        const step = (delta) => {
          idx = (idx + delta + models.length) % models.length;
          vp.setMesh(models[idx]);
          if (nameEl) nameEl.textContent = models[idx];
        };
        const prevBtn = viewerRoot.querySelector("[data-viewer-prev]");
        const nextBtn = viewerRoot.querySelector("[data-viewer-next]");
        if (prevBtn) prevBtn.addEventListener("click", () => step(-1));
        if (nextBtn) nextBtn.addEventListener("click", () => step(1));

        const viewerWire = viewerRoot.querySelector("[data-viewer-wireframe]");
        if (viewerWire) {
          viewerWire.addEventListener("click", () => {
            const nextWire = vp.mode !== "wireframe";
            vp.setMode(nextWire ? "wireframe" : "shaded");
            viewerWire.setAttribute("aria-pressed", nextWire ? "true" : "false");
          });
        }
      }
    }
  }

  // ---- Sortable & Filterable UI Mock Tables (Explorer & Radio) ----
  function initSortableTables() {
    document.querySelectorAll("[data-mock-table-root]").forEach((root) => {
      const table = root.querySelector("table");
      if (!table) return;
      const tbody = table.querySelector("tbody");
      const filterInput = root.querySelector("[data-table-filter]");
      const statusOut = root.querySelector("[data-table-status]");
      let sortCol = -1;
      let sortDir = 1;

      function updateSelection(row) {
        tbody.querySelectorAll("tr").forEach((r) => r.classList.remove("is-selected"));
        row.classList.add("is-selected");
        const firstCell = row.cells[0] ? row.cells[0].textContent.trim() : "";
        if (statusOut && firstCell) {
          statusOut.textContent = `Selected: ${firstCell}`;
        }
      }

      tbody.querySelectorAll("tr").forEach((row) => {
        row.addEventListener("click", () => updateSelection(row));
      });

      root.querySelectorAll("[data-sort-col]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const col = Number(btn.getAttribute("data-sort-col"));
          if (sortCol === col) sortDir = -sortDir;
          else {
            sortCol = col;
            sortDir = 1;
          }
          root.querySelectorAll("[data-sort-col]").forEach((b) => {
            b.removeAttribute("aria-sort");
          });
          btn.setAttribute("aria-sort", sortDir === 1 ? "ascending" : "descending");

          const rows = Array.from(tbody.querySelectorAll("tr"));
          rows.sort((a, b) => {
            const ta = (a.cells[col] ? a.cells[col].textContent : "").trim().toLowerCase();
            const tb = (b.cells[col] ? b.cells[col].textContent : "").trim().toLowerCase();
            return ta.localeCompare(tb) * sortDir;
          });
          rows.forEach((r) => tbody.appendChild(r));
        });
      });

      if (filterInput) {
        filterInput.addEventListener("input", () => {
          const q = filterInput.value.trim().toLowerCase();
          let visible = 0;
          tbody.querySelectorAll("tr").forEach((row) => {
            const match = !q || row.textContent.toLowerCase().includes(q);
            row.hidden = !match;
            if (match) visible++;
          });
          if (statusOut) {
            statusOut.textContent = visible === 0 ? "No matching rows" : "Filtered view";
          }
        });
      }
    });
  }

  // ---- Interactive Audio Waveform Canvas Mock (procedural signal only) ----
  function initWaveforms() {
    document.querySelectorAll("[data-waveform]").forEach((root) => {
      const canvas = root.querySelector("canvas");
      if (!canvas) return;
      const playBtn = root.querySelector("[data-wf-play]");
      const muteBtn = root.querySelector("[data-wf-mute]");
      const volSlider = root.querySelector("[data-wf-volume]");
      const volText = root.querySelector("[data-wf-vol-text]");

      let pos = 0.28;
      let playing = false;
      let muted = false;
      let volume = 80;
      let dragging = false;
      let raf = 0;
      let lastTs = 0;

      // Deterministic procedural peak & RMS bars
      const barCount = 96;
      const peaks = new Float32Array(barCount);
      const rms = new Float32Array(barCount);
      for (let i = 0; i < barCount; i++) {
        const t = i / barCount;
        const env = Math.sin(t * Math.PI) * 0.65 + 0.35;
        const p =
          (0.38 +
            0.32 * Math.abs(Math.sin(i * 0.42)) +
            0.22 * Math.abs(Math.cos(i * 1.17))) *
          env;
        peaks[i] = Math.min(0.94, p);
        rms[i] = peaks[i] * 0.56;
      }

      function draw() {
        const rect = canvas.getBoundingClientRect();
        const dpr = Math.min(window.devicePixelRatio || 1, 2);
        const w = Math.max(1, Math.round(rect.width * dpr));
        const h = Math.max(1, Math.round(rect.height * dpr));
        if (canvas.width !== w || canvas.height !== h) {
          canvas.width = w;
          canvas.height = h;
        }
        const ctx = canvas.getContext("2d");
        if (!ctx) return;

        ctx.fillStyle = "#141416";
        ctx.fillRect(0, 0, w, h);

        // Center baseline
        const mid = h * 0.5;
        ctx.strokeStyle = "#2A2A30";
        ctx.lineWidth = Math.max(1, dpr);
        ctx.beginPath();
        ctx.moveTo(0, mid);
        ctx.lineTo(w, mid);
        ctx.stroke();

        const gain = muted ? 0.12 : volume / 100;
        const step = w / barCount;
        const bw = Math.max(1.5, step * 0.62);

        for (let i = 0; i < barCount; i++) {
          const x = i * step + (step - bw) * 0.5;
          const played = i / barCount <= pos;
          const ph = peaks[i] * (h * 0.44) * gain;
          const rh = rms[i] * (h * 0.44) * gain;

          ctx.fillStyle = played ? "#7FA7DC" : "#3E4756";
          ctx.fillRect(x, mid - ph, bw, ph * 2);

          ctx.fillStyle = played ? "#E0B050" : "#6A5A3A";
          ctx.fillRect(x, mid - rh, bw, rh * 2);
        }

        // Playhead
        const px = pos * w;
        ctx.strokeStyle = "#3B82F6";
        ctx.lineWidth = Math.max(2, dpr * 1.5);
        ctx.beginPath();
        ctx.moveTo(px, 0);
        ctx.lineTo(px, h);
        ctx.stroke();
      }

      root._redraw = draw;

      function setPosFromClient(clientX) {
        const rect = canvas.getBoundingClientRect();
        pos = Math.max(0, Math.min(1, (clientX - rect.left) / Math.max(1, rect.width)));
        draw();
      }

      canvas.addEventListener("pointerdown", (e) => {
        dragging = true;
        canvas.setPointerCapture(e.pointerId);
        setPosFromClient(e.clientX);
      });
      canvas.addEventListener("pointermove", (e) => {
        if (dragging) setPosFromClient(e.clientX);
      });
      const stopDrag = () => {
        dragging = false;
      };
      canvas.addEventListener("pointerup", stopDrag);
      canvas.addEventListener("pointercancel", stopDrag);

      function stepPlay(ts) {
        raf = 0;
        if (!playing) return;
        const dt = Math.min(0.05, (ts - lastTs) / 1000);
        lastTs = ts;
        pos = (pos + dt * 0.14) % 1;
        draw();
        raf = requestAnimationFrame(stepPlay);
      }

      if (playBtn) {
        playBtn.addEventListener("click", () => {
          playing = !playing;
          playBtn.setAttribute("aria-pressed", playing ? "true" : "false");
          playBtn.textContent = playing ? "Stop" : "Preview";
          if (playing && !mqlReduced.matches) {
            lastTs = performance.now();
            raf = requestAnimationFrame(stepPlay);
          } else if (raf) {
            cancelAnimationFrame(raf);
            raf = 0;
          }
        });
      }

      if (muteBtn) {
        muteBtn.addEventListener("click", () => {
          muted = !muted;
          muteBtn.setAttribute("aria-pressed", muted ? "true" : "false");
          muteBtn.textContent = muted ? "Unmute" : "Mute";
          draw();
        });
      }

      if (volSlider) {
        volSlider.addEventListener("input", () => {
          volume = Number(volSlider.value);
          if (volText) volText.textContent = `${volume}%`;
          draw();
        });
      }

      if ("ResizeObserver" in window) {
        new ResizeObserver(draw).observe(canvas);
      }
      draw();
    });
  }

  // ---- Shader View Switcher (ISA / Pseudo-HLSL) ----
  function initShaderSwitchers() {
    document.querySelectorAll("[data-shader-mock]").forEach((root) => {
      root.querySelectorAll("[data-shader-tab]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const target = btn.getAttribute("data-shader-tab");
          root.querySelectorAll("[data-shader-tab]").forEach((b) => {
            b.setAttribute("aria-pressed", b === btn ? "true" : "false");
          });
          root.querySelectorAll("[data-shader-panel]").forEach((panel) => {
            panel.hidden = panel.getAttribute("data-shader-panel") !== target;
          });
        });
      });
    });
  }

  // ---- Video Timeline Mock ----
  function initVideoMock() {
    document.querySelectorAll("[data-video-mock]").forEach((root) => {
      const btn = root.querySelector("[data-video-play]");
      const scrub = root.querySelector("[data-video-scrub]");
      const status = root.querySelector("[data-video-status]");
      let playing = false;
      let timer = 0;

      function updateStatus() {
        if (!status || !scrub) return;
        status.textContent = playing ? "Playing Bink 2 stream via local radvideo64.exe" : "Paused";
      }

      if (btn && scrub) {
        btn.addEventListener("click", () => {
          playing = !playing;
          btn.setAttribute("aria-pressed", playing ? "true" : "false");
          btn.textContent = playing ? "Stop" : "Play";
          updateStatus();
          if (playing && !mqlReduced.matches) {
            timer = window.setInterval(() => {
              const next = (Number(scrub.value) + 1) % 101;
              scrub.value = String(next);
            }, 90);
          } else {
            window.clearInterval(timer);
          }
        });
      }
    });
  }

  // ---- CLI Command Filter ----
  function initCliFilter() {
    const search = document.querySelector("[data-cli-search]");
    const rows = Array.from(document.querySelectorAll("[data-cli-row]"));
    const tabs = Array.from(document.querySelectorAll("[data-cli-cat]"));
    const emptyBox = document.querySelector("[data-cli-empty]");
    const resetBtn = document.querySelector("[data-cli-reset]");
    if (!search || rows.length === 0) return;

    let activeCat = "all";

    const tabBar = tabs[0] && tabs[0].parentElement;
    let tabInd = null;
    function placeTabInd(el, instant) {
      if (!tabBar || !tabInd || !el || tabBar.offsetParent === null) return;
      const w = el.offsetWidth;
      if (w === 0) return;
      if (instant) tabInd.style.transition = "none";
      tabInd.style.width = `${w}px`;
      tabInd.style.height = `${el.offsetHeight}px`;
      tabInd.style.transform = `translate3d(${el.offsetLeft}px, ${el.offsetTop}px, 0)`;
      tabInd.style.opacity = "1";
      if (instant) {
        void tabInd.offsetWidth;
        tabInd.style.transition = "";
      }
    }
    if (tabBar) {
      tabInd = document.createElement("span");
      tabInd.className = "filter-indicator";
      tabInd.setAttribute("aria-hidden", "true");
      tabBar.prepend(tabInd);
      tabBar.classList.add("has-indicator");
      window.addEventListener("resize", () => {
        const cur = tabs.find((t) => t.getAttribute("aria-pressed") === "true") || tabs[0];
        placeTabInd(cur, true);
      }, { passive: true });
      window.requestAnimationFrame(() => placeTabInd(tabs[0], true));
      if (document.fonts && document.fonts.ready) {
        document.fonts.ready.then(() => {
          const cur = tabs.find((t) => t.getAttribute("aria-pressed") === "true") || tabs[0];
          placeTabInd(cur, true);
        });
      }
    }

    function applyFilter(animateRows) {
      const q = search.value.trim().toLowerCase();
      let shown = 0;
      rows.forEach((row) => {
        const cat = row.getAttribute("data-cli-row") || "";
        const catOk = activeCat === "all" || cat === activeCat;
        const textOk = !q || row.textContent.toLowerCase().includes(q);
        const visible = catOk && textOk;
        row.hidden = !visible;
        if (visible) {
          if (animateRows && !mqlReduced.matches) {
            row.style.setProperty("--stagger-i", String(Math.min(shown, 12)));
            row.classList.remove("is-row-enter");
            void row.offsetWidth;
            row.classList.add("is-row-enter");
          }
          shown++;
        }
      });
      if (emptyBox) emptyBox.hidden = shown > 0;
    }

    search.addEventListener("input", () => applyFilter(false));
    tabs.forEach((tab) => {
      tab.addEventListener("click", () => {
        activeCat = tab.getAttribute("data-cli-cat") || "all";
        tabs.forEach((t) => t.setAttribute("aria-pressed", t === tab ? "true" : "false"));
        placeTabInd(tab, false);
        applyFilter(true);
      });
    });

    if (resetBtn) {
      resetBtn.addEventListener("click", () => {
        search.value = "";
        activeCat = "all";
        tabs.forEach((t) => {
          t.setAttribute("aria-pressed", t.getAttribute("data-cli-cat") === "all" ? "true" : "false");
        });
        placeTabInd(tabs[0], false);
        applyFilter(true);
        search.focus();
      });
    }
  }

  // ---- Top Scroll Progress Hairline (GPU scaleX, passive rAF-batched) ----
  function initScrollProgress() {
    const header = document.querySelector(".site-header");
    if (!header) return;
    const bar = document.createElement("div");
    bar.className = "scroll-progress";
    bar.setAttribute("aria-hidden", "true");
    header.appendChild(bar);

    let scheduled = false;
    function update() {
      scheduled = false;
      const maxScroll = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
      const ratio = Math.max(0, Math.min(1, window.scrollY / maxScroll));
      bar.style.transform = `scaleX(${ratio.toFixed(4)})`;
    }

    function onScroll() {
      if (!scheduled) {
        scheduled = true;
        window.requestAnimationFrame(update);
      }
    }

    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll, { passive: true });
    update();
  }

  // ---- Sliding Header Navigation Indicator (transform + width, zero idle work) ----
  function initNavIndicator() {
    const nav = document.querySelector(".site-nav");
    if (!nav) return;
    const links = Array.from(nav.querySelectorAll(".nav-link"));
    if (links.length === 0) return;

    const indicator = document.createElement("span");
    indicator.className = "nav-indicator";
    indicator.setAttribute("aria-hidden", "true");
    nav.prepend(indicator);
    nav.classList.add("has-indicator");

    const activeLink = nav.querySelector(".nav-link[aria-current='page']") || links[0];

    function place(el, instant) {
      if (!el || nav.offsetParent === null) return;
      const w = el.offsetWidth;
      if (w === 0) return;
      if (instant) indicator.style.transition = "none";
      indicator.style.width = `${w}px`;
      indicator.style.transform = `translate3d(${el.offsetLeft}px, 0, 0)`;
      indicator.style.opacity = "1";
      if (instant) {
        void indicator.offsetWidth;
        indicator.style.transition = "";
      }
    }

    links.forEach((link) => {
      link.addEventListener("mouseenter", () => place(link, false));
      link.addEventListener("focus", () => place(link, false));
    });
    nav.addEventListener("mouseleave", () => place(activeLink, false));
    nav.addEventListener("focusout", (e) => {
      if (!nav.contains(e.relatedTarget)) place(activeLink, false);
    });
    window.addEventListener("resize", () => place(activeLink, true), { passive: true });

    window.requestAnimationFrame(() => place(activeLink, true));
    if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(() => place(activeLink, true));
    }
  }

  // ---- Progressive Staggered Scroll Reveal ----
  function initReveal() {
    if (mqlReduced.matches || !("IntersectionObserver" in window)) return;

    // Assign stagger indices to grouped children once
    document.querySelectorAll(".spec-list, .split-grid-even").forEach((group) => {
      group.querySelectorAll(":scope > .spec-item").forEach((el, i) => {
        el.style.setProperty("--stagger-i", String(Math.min(i, 8)));
      });
    });
    document.querySelectorAll(".feature-points").forEach((list) => {
      list.querySelectorAll(":scope > li").forEach((li, i) => {
        li.style.setProperty("--stagger-i", String(Math.min(i, 6)));
      });
    });
    document.querySelectorAll(".lineage-list").forEach((list) => {
      list.querySelectorAll(":scope > .lineage-item").forEach((li, i) => {
        li.style.setProperty("--stagger-i", String(Math.min(i, 6)));
      });
    });

    const targets = Array.from(document.querySelectorAll(".reveal, .hero, .site-footer"));
    if (targets.length === 0) return;

    document.documentElement.classList.add("js-ready");

    const revealEl = (el) => {
      el.classList.add("is-visible");
      const rows = el.querySelectorAll(".data-table tbody tr");
      rows.forEach((r, i) => {
        r.style.setProperty("--stagger-i", String(Math.min(i, 12)));
        r.classList.add("is-row-enter");
      });
    };

    const io = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            revealEl(entry.target);
            io.unobserve(entry.target);
          }
        });
      },
      { rootMargin: "0px 0px -30px 0px", threshold: 0.03 }
    );
    targets.forEach((el) => {
      const r = el.getBoundingClientRect();
      if (r.top < window.innerHeight * 0.96) {
        revealEl(el);
      } else {
        io.observe(el);
      }
    });
  }

  document.addEventListener("DOMContentLoaded", () => {
    initTheme();
    initMobileMenu();
    initScrollProgress();
    initNavIndicator();
    initCopyButtons();
    initTextureInspectors();
    initJellyHero();
    initHomeWorkbench();
    initFeatureViewports();
    initSortableTables();
    initWaveforms();
    initShaderSwitchers();
    initVideoMock();
    initCliFilter();
    initReveal();
  });
})();
