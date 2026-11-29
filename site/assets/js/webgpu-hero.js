/* CrabForge full-viewport WebGPU Jelly-Physics "Crab Forge" hero renderer.
 * Uses WebGPU compute shaders for coupled mass-spring-damper lattice physics
 * and SDF beveled elastomer shading, with an automatic Canvas 2D fallback.
 */

(function (global) {
  "use strict";

  const reducedMotionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");

  const NX = 72;
  const NY = 24;
  const NODE_COUNT = NX * NY;

  // ---- Exact O(W*H) 2D Euclidean Distance Transform (Felzenszwalb-Huttenlocher) ----
  function edt1d(f, n, d, v, z) {
    let k = 0;
    v[0] = 0;
    z[0] = -1e20;
    z[1] = 1e20;
    for (let q = 1; q < n; q++) {
      let s = ((f[q] + q * q) - (f[v[k]] + v[k] * v[k])) / (2 * q - 2 * v[k]);
      while (s <= z[k]) {
        k--;
        s = ((f[q] + q * q) - (f[v[k]] + v[k] * v[k])) / (2 * q - 2 * v[k]);
      }
      k++;
      v[k] = q;
      z[k] = s;
      z[k + 1] = 1e20;
    }
    k = 0;
    for (let q = 0; q < n; q++) {
      while (z[k + 1] < q) k++;
      const dq = q - v[k];
      d[q] = dq * dq + f[v[k]];
    }
  }

  function computeEDT(grid, w, h) {
    const maxDim = Math.max(w, h);
    const f = new Float32Array(maxDim);
    const d = new Float32Array(maxDim);
    const v = new Int32Array(maxDim);
    const z = new Float32Array(maxDim + 1);

    // Columns
    for (let x = 0; x < w; x++) {
      for (let y = 0; y < h; y++) f[y] = grid[y * w + x];
      edt1d(f, h, d, v, z);
      for (let y = 0; y < h; y++) grid[y * w + x] = d[y];
    }
    // Rows
    for (let y = 0; y < h; y++) {
      const row = y * w;
      for (let x = 0; x < w; x++) f[x] = grid[row + x];
      edt1d(f, w, d, v, z);
      for (let x = 0; x < w; x++) grid[row + x] = Math.sqrt(d[x]);
    }
  }

  function loadLogoImage(src) {
    return new Promise((resolve) => {
      const img = new Image();
      img.onload = () => resolve(img);
      img.onerror = () => resolve(null);
      img.src = src;
    });
  }

  // ---- Bake crisp high-res Crab logo + "Crab Forge" SDF & smooth 3D bevel normal texture ----
  function bakeGlyphTexture(stacked, logoImg) {
    const hasLogo = Boolean(logoImg && logoImg.naturalWidth > 0);
    const w = stacked ? 640 : 1280;
    const h = stacked ? (hasLogo ? 560 : 420) : (hasLogo ? 520 : 340);
    const off = document.createElement("canvas");
    off.width = w;
    off.height = h;
    const ctx = off.getContext("2d", { willReadFrequently: true });

    ctx.clearRect(0, 0, w, h);
    ctx.fillStyle = "#FFFFFF";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";

    let splitVal = 0.48;
    let textTopV = 0.0;

    if (stacked) {
      if (hasLogo) {
        const logoSize = 188;
        ctx.drawImage(logoImg, (w - logoSize) * 0.5, 24, logoSize, logoSize);
        ctx.font = '800 148px "Inter", system-ui, sans-serif';
        ctx.fillText("Crab", w * 0.5, 296);
        ctx.fillText("Forge", w * 0.5, 452);
        textTopV = 0.42;
        splitVal = 0.67;
      } else {
        ctx.font = '800 162px "Inter", system-ui, sans-serif';
        ctx.fillText("Crab", w * 0.5, h * 0.30);
        ctx.fillText("Forge", w * 0.5, h * 0.72);
        splitVal = 0.51;
      }
    } else {
      if (hasLogo) {
        const logoSize = 204;
        ctx.drawImage(logoImg, (w - logoSize) * 0.5, 22, logoSize, logoSize);
        ctx.font = '800 206px "Inter", system-ui, sans-serif';
        const fullText = "Crab Forge";
        const totalW = ctx.measureText(fullText).width;
        const crabW = ctx.measureText("Crab ").width;
        const startX = (w - totalW) * 0.5;
        ctx.textAlign = "left";
        ctx.fillText(fullText, startX, 376);
        textTopV = 0.47;
        splitVal = (startX + crabW - 8) / w;
      } else {
        ctx.font = '800 212px "Inter", system-ui, sans-serif';
        const fullText = "Crab Forge";
        const totalW = ctx.measureText(fullText).width;
        const crabW = ctx.measureText("Crab ").width;
        const startX = (w - totalW) * 0.5;
        ctx.textAlign = "left";
        ctx.fillText(fullText, startX, h * 0.52);
        splitVal = (startX + crabW - 8) / w;
      }
    }

    const src = ctx.getImageData(0, 0, w, h).data;
    const n = w * h;
    const INF = 1e12;
    const dIn = new Float32Array(n);
    const dOut = new Float32Array(n);

    for (let i = 0; i < n; i++) {
      const inside = src[i * 4 + 3] >= 128;
      dIn[i] = inside ? INF : 0;
      dOut[i] = inside ? 0 : INF;
    }

    computeEDT(dIn, w, h);
    computeEDT(dOut, w, h);

    // Smooth quarter-round gelatinous dome profile + 2 separable blur passes
    // to eliminate sharp medial-axis ridges for a liquid-smooth pillow bevel.
    const bevelRadius = stacked ? 18.0 : 24.0;
    const heightMap = new Float32Array(n);
    const tmpMap = new Float32Array(n);
    for (let i = 0; i < n; i++) {
      const t = Math.min(1.0, dIn[i] / bevelRadius);
      const inv = 1.0 - t;
      heightMap[i] = Math.sqrt(Math.max(0.0, 1.0 - inv * inv));
    }

    const blurR = stacked ? 3 : 4;
    for (let pass = 0; pass < 2; pass++) {
      // Horizontal box blur
      for (let y = 0; y < h; y++) {
        const row = y * w;
        for (let x = 0; x < w; x++) {
          let sum = 0;
          let cnt = 0;
          const x0 = Math.max(0, x - blurR);
          const x1 = Math.min(w - 1, x + blurR);
          for (let k = x0; k <= x1; k++) {
            sum += heightMap[row + k];
            cnt++;
          }
          tmpMap[row + x] = sum / cnt;
        }
      }
      // Vertical box blur
      for (let x = 0; x < w; x++) {
        for (let y = 0; y < h; y++) {
          let sum = 0;
          let cnt = 0;
          const y0 = Math.max(0, y - blurR);
          const y1 = Math.min(h - 1, y + blurR);
          for (let k = y0; k <= y1; k++) {
            sum += tmpMap[k * w + x];
            cnt++;
          }
          heightMap[y * w + x] = sum / cnt;
        }
      }
    }

    // Pack RGBA8:
    // R = normalized signed distance (0.5 at edge, spread +/- 14px)
    // G = bevel normal X (0.5 + 0.5*nx)
    // B = bevel normal Y (0.5 + 0.5*ny)
    // A = interior pillow thickness (0..1)
    const rgba = new Uint8Array(n * 4);
    const sdRange = 14.0;
    const slopeScale = 3.2;

    for (let y = 0; y < h; y++) {
      const ym = Math.max(0, y - 1);
      const yp = Math.min(h - 1, y + 1);
      for (let x = 0; x < w; x++) {
        const xm = Math.max(0, x - 1);
        const xp = Math.min(w - 1, x + 1);
        const i = y * w + x;

        const sd = dIn[i] - dOut[i];
        const sdNorm = Math.max(0, Math.min(1, 0.5 + sd / (2 * sdRange)));

        const dhdx = (heightMap[y * w + xp] - heightMap[y * w + xm]) * slopeScale;
        const dhdy = (heightMap[yp * w + x] - heightMap[ym * w + x]) * slopeScale;
        let nx = -dhdx;
        let ny = -dhdy;
        let nz = 1.0;
        const len = Math.hypot(nx, ny, nz) || 1.0;
        nx /= len;
        ny /= len;

        const o = i * 4;
        rgba[o] = Math.round(sdNorm * 255);
        rgba[o + 1] = Math.round((0.5 + 0.5 * nx) * 255);
        rgba[o + 2] = Math.round((0.5 + 0.5 * ny) * 255);
        rgba[o + 3] = Math.round(heightMap[i] * 255);
      }
    }

    return { width: w, height: h, rgba, splitVal, textTopV, stacked, hasLogo, canvas2d: off };
  }

  // ---- WGSL Compute Shader: Coupled Elastic Mass-Spring-Damper Jelly Lattice ----
  const WGSL_COMPUTE = /* wgsl */ `
    struct SimUniforms {
      grid: vec4<f32>,      // x: NX, y: NY, z: dt, w: time
      pointer: vec4<f32>,   // x: uvX, y: uvY, z: velX, w: velY
      interact: vec4<f32>,  // x: hovering (0..1), y: pokeStrength, z: pokeX, w: pokeY
      visual: vec4<f32>,    // x: splitVal, y: aspect, z: isLight, w: idleAmp
      bounds: vec4<f32>,    // x: halfW, y: halfH, z: centerY, w: stacked (0/1)
    };

    struct Node {
      disp: vec4<f32>, // xyz displacement, w strain
      vel: vec4<f32>,  // xyz velocity, w spare
    };

    @group(0) @binding(0) var<uniform> u: SimUniforms;
    @group(0) @binding(1) var<storage, read> src: array<Node>;
    @group(0) @binding(2) var<storage, read_write> dst: array<Node>;

    fn nodeIdx(ix: i32, iy: i32, nx: i32) -> u32 {
      return u32(iy * nx + ix);
    }

    fn sampleDisp(ix: i32, iy: i32, nx: i32, ny: i32) -> vec3<f32> {
      let cx = clamp(ix, 0, nx - 1);
      let cy = clamp(iy, 0, ny - 1);
      return src[nodeIdx(cx, cy, nx)].disp.xyz;
    }

    @compute @workgroup_size(8, 8)
    fn csMain(@builtin(global_invocation_id) gid: vec3<u32>) {
      let nx = i32(u.grid.x);
      let ny = i32(u.grid.y);
      let ix = i32(gid.x);
      let iy = i32(gid.y);
      if (ix >= nx || iy >= ny) {
        return;
      }

      let idx = nodeIdx(ix, iy, nx);
      let cur = src[idx];
      var d = cur.disp.xyz;
      var v = cur.vel.xyz;
      let dt = u.grid.z;
      let t = u.grid.w;

      let uv = vec2<f32>(f32(ix) / f32(nx - 1), f32(iy) / f32(ny - 1));

      // Restoring anchor spring (keeps letters readable and springy)
      let kHome = 64.0;
      var force = -d * kHome;

      // Structural neighbor springs (propagates cohesive gelatinous waves across letters)
      let dL = sampleDisp(ix - 1, iy, nx, ny);
      let dR = sampleDisp(ix + 1, iy, nx, ny);
      let dU = sampleDisp(ix, iy - 1, nx, ny);
      let dD = sampleDisp(ix, iy + 1, nx, ny);
      let lapStruct = (dL + dR + dU + dD) - 4.0 * d;
      force += lapStruct * 165.0;

      // Diagonal shear springs (volume-preserving jelly elasticity)
      let dLU = sampleDisp(ix - 1, iy - 1, nx, ny);
      let dRU = sampleDisp(ix + 1, iy - 1, nx, ny);
      let dLD = sampleDisp(ix - 1, iy + 1, nx, ny);
      let dRD = sampleDisp(ix + 1, iy + 1, nx, ny);
      let lapShear = (dLU + dRU + dLD + dRD) - 4.0 * d;
      force += lapShear * 82.0;

      // 2-hop bending springs (smooth rubbery curvature that preserves letterforms)
      let dL2 = sampleDisp(ix - 2, iy, nx, ny);
      let dR2 = sampleDisp(ix + 2, iy, nx, ny);
      let dU2 = sampleDisp(ix, iy - 2, nx, ny);
      let dD2 = sampleDisp(ix, iy + 2, nx, ny);
      let lapBend = (dL2 + dR2 + dU2 + dD2) - 4.0 * d;
      force += lapBend * 38.0;

      // Subtle living idle wave (disabled when paused or prefers-reduced-motion)
      if (u.visual.w > 0.001) {
        let waveA = sin(uv.x * 6.8 - t * 1.85 + uv.y * 1.8);
        let waveB = cos(uv.x * 3.6 + t * 1.25 - uv.y * 3.0);
        force.z += (waveA * 0.65 + waveB * 0.35) * 0.62 * u.visual.w;
        force.y += cos(uv.x * 4.8 - t * 1.5) * 0.14 * u.visual.w;
      }

      // Interactive pointer brush: cohesive velocity-coupled shear drag + bouncy 3D bulge
      let hover = u.interact.x;
      if (hover > 0.001) {
        let aspectRatio = max(0.5, u.bounds.x / max(0.01, u.bounds.y));
        var diff = uv - u.pointer.xy;
        diff.x *= aspectRatio;
        let r2 = dot(diff, diff);
        let r = sqrt(r2);

        // Smooth Gaussian touch footprint + subtle raised elastic collar
        let influence = exp(-r2 * 11.5) * hover;
        let collar = exp(-pow(r - 0.28, 2.0) * 32.0) * hover;

        // Drag jelly smoothly along pointer velocity (classic tactile jiggle feel)
        let pVel = u.pointer.zw;
        let speed = min(length(pVel), 0.22);
        force.x += pVel.x * influence * 58.0;
        force.y += pVel.y * influence * 58.0;

        // Subtle squishy displacement + lifted elastic bulge toward cursor
        let dir = diff / max(r, 0.06);
        force.x += dir.x * influence * (0.45 + speed * 3.2);
        force.y += dir.y * influence * (0.45 + speed * 3.2);
        force.z += (influence * (4.6 + speed * 18.0) - collar * 1.9);
      }

      // Click / tap juicy radial jelly pop + travelling ripple
      let poke = u.interact.y;
      if (poke > 0.001) {
        let aspectRatio = max(0.5, u.bounds.x / max(0.01, u.bounds.y));
        var pd = uv - u.interact.zw;
        pd.x *= aspectRatio;
        let pr2 = dot(pd, pd);
        let pr = sqrt(pr2);
        let pInf = exp(-pr2 * 8.5) * poke;
        let pDir = pd / max(pr, 0.08);
        force.x += pDir.x * pInf * 5.5;
        force.y += pDir.y * pInf * 5.5;
        force.z += pInf * 24.0;
      }

      // Semi-implicit Euler integration with bouncy underdamped jelly viscosity
      v += force * dt;
      let damp = exp(-3.15 * dt);
      v *= damp;
      d += v * dt;

      // Softly bound displacement so letters stay sculptural and legible on fast flicks
      d.x = clamp(d.x, -0.055, 0.055);
      d.y = clamp(d.y, -0.068, 0.068);
      d.z = clamp(d.z, -0.32, 0.42);

      // Compute local elastic strain magnitude for specular sheen modulation
      let stretchX = length(dR - dL);
      let stretchY = length(dD - dU);
      let strain = clamp((stretchX + stretchY) * 7.5 + abs(d.z) * 1.4, 0.0, 1.0);

      dst[idx].disp = vec4<f32>(d, strain);
      dst[idx].vel = vec4<f32>(v, 0.0);
    }
  `;

  // ---- WGSL Render Shader: Sculpted Elastomer Jelly Text + Displaced Depth Shadow + Crisp Grid ----
  const WGSL_RENDER = /* wgsl */ `
    struct SimUniforms {
      grid: vec4<f32>,
      pointer: vec4<f32>,
      interact: vec4<f32>,
      visual: vec4<f32>,    // x: splitVal, y: aspect, z: isLight, w: idleAmp
      bounds: vec4<f32>,    // x: halfW, y: halfH, z: centerY, w: stacked (0/1)
    };

    struct Node {
      disp: vec4<f32>,
      vel: vec4<f32>,
    };

    @group(0) @binding(0) var<uniform> u: SimUniforms;
    @group(0) @binding(1) var<storage, read> nodes: array<Node>;
    @group(0) @binding(2) var glyphSampler: sampler;
    @group(0) @binding(3) var glyphTex: texture_2d<f32>;

    // ---- Subtle architectural background coordinate grid ----
    struct BgOut {
      @builtin(position) pos: vec4<f32>,
      @location(0) uv: vec2<f32>,
    };

    @vertex
    fn vsBg(@builtin(vertex_index) vid: u32) -> BgOut {
      var pts = array<vec2<f32>, 3>(
        vec2<f32>(-1.0, -1.0),
        vec2<f32>(3.0, -1.0),
        vec2<f32>(-1.0, 3.0)
      );
      let p = pts[vid];
      var out: BgOut;
      out.pos = vec4<f32>(p, 0.0, 1.0);
      out.uv = p * 0.5 + vec2<f32>(0.5);
      return out;
    }

    @fragment
    fn fsBg(in: BgOut) -> @location(0) vec4<f32> {
      let isLight = u.visual.z > 0.5;
      let baseCol = select(vec3<f32>(0.0941, 0.0941, 0.1020), vec3<f32>(1.0, 1.0, 1.0), isLight);
      let lineCol = select(vec3<f32>(0.185, 0.188, 0.212), vec3<f32>(0.885, 0.885, 0.90), isLight);

      // Subtle architectural grid lines fading cleanly toward edges
      let coord = vec2<f32>((in.uv.x - 0.5) * u.visual.y, in.uv.y - 0.5);
      let spacing = 0.11;
      let cell = abs(fract(coord / spacing + 0.5) - 0.5) * spacing;
      let fw = max(fwidth(coord.x), 0.0012);
      let gx = 1.0 - smoothstep(0.0, fw * 1.15, cell.x);
      let gy = 1.0 - smoothstep(0.0, fw * 1.15, cell.y);
      let gridMask = max(gx, gy);

      let radFade = smoothstep(0.92, 0.18, length(vec2<f32>(coord.x * 0.65, coord.y * 1.15)));
      let col = mix(baseCol, lineCol, gridMask * radFade * 0.55);

      return vec4<f32>(col, 1.0);
    }

    // ---- Shared Jelly Mesh Vertex Stage ----
    struct MeshOut {
      @builtin(position) clipPos: vec4<f32>,
      @location(0) uv: vec2<f32>,
      @location(1) physNormal: vec3<f32>,
      @location(2) strain: f32,
      @location(3) liftZ: f32,
    };

    fn fetchDisp(ix: i32, iy: i32, nx: i32, ny: i32) -> vec4<f32> {
      let cx = clamp(ix, 0, nx - 1);
      let cy = clamp(iy, 0, ny - 1);
      return nodes[u32(cy * nx + cx)].disp;
    }

    fn buildVertex(vid: u32, isShadow: bool) -> MeshOut {
      let nx = i32(u.grid.x);
      let ny = i32(u.grid.y);
      let ix = i32(vid) % nx;
      let iy = i32(vid) / nx;

      let uv = vec2<f32>(f32(ix) / f32(nx - 1), f32(iy) / f32(ny - 1));
      let cur = fetchDisp(ix, iy, nx, ny);
      let dL = fetchDisp(ix - 1, iy, nx, ny).xyz;
      let dR = fetchDisp(ix + 1, iy, nx, ny).xyz;
      let dU = fetchDisp(ix, iy - 1, nx, ny).xyz;
      let dD = fetchDisp(ix, iy + 1, nx, ny).xyz;

      // Deformed mesh outward normal (+Z toward viewer) from neighbor displacements
      let stepX = (2.0 * u.bounds.x) / f32(nx - 1);
      let stepY = (2.0 * u.bounds.y) / f32(ny - 1);
      let tanX = vec3<f32>(
        stepX * 2.0 + (dR.x - dL.x) * u.bounds.x * 2.0,
        -(dR.y - dL.y) * u.bounds.y * 2.0,
        (dR.z - dL.z) * 0.52
      );
      let tanUp = vec3<f32>(
        -(dD.x - dU.x) * u.bounds.x * 2.0,
        stepY * 2.0 + (dD.y - dU.y) * u.bounds.y * 2.0,
        -(dD.z - dU.z) * 0.52
      );
      let n = normalize(cross(tanX, tanUp));

      // Perspective-like 3D jelly pop scale from Z lift
      let zLift = cur.z;
      let zScale = 1.0 + zLift * 0.11;
      let localX = (uv.x * 2.0 - 1.0) * u.bounds.x;
      let localY = ((1.0 - uv.y) * 2.0 - 1.0) * u.bounds.y;

      var x = localX * zScale + cur.x * u.bounds.x * 1.45;
      var y = localY * zScale - cur.y * u.bounds.y * 1.45 + u.bounds.z;

      if (isShadow) {
        let drop = 0.018 + max(0.0, zLift) * 0.045;
        x += drop * 0.45 / max(0.7, u.visual.y);
        y -= drop;
      }

      var out: MeshOut;
      out.clipPos = vec4<f32>(x, y, 0.0, 1.0);
      out.uv = uv;
      out.physNormal = n;
      out.strain = cur.w;
      out.liftZ = zLift;
      return out;
    }

    @vertex
    fn vsShadow(@builtin(vertex_index) vid: u32) -> MeshOut {
      return buildVertex(vid, true);
    }

    @fragment
    fn fsShadow(in: MeshOut) -> @location(0) vec4<f32> {
      let s = textureSample(glyphTex, glyphSampler, in.uv);
      let alpha = smoothstep(0.42, 0.56, s.r);
      if (alpha < 0.005) { discard; }
      let isLight = u.visual.z > 0.5;
      let shadowAlpha = select(0.32, 0.14, isLight) * alpha;
      return vec4<f32>(0.02, 0.02, 0.03, shadowAlpha);
    }

    @vertex
    fn vsJelly(@builtin(vertex_index) vid: u32) -> MeshOut {
      return buildVertex(vid, false);
    }

    @fragment
    fn fsJelly(in: MeshOut) -> @location(0) vec4<f32> {
      let s = textureSample(glyphTex, glyphSampler, in.uv);

      // Ultra-crisp resolution-independent SDF anti-aliasing
      let fw = max(fwidth(s.r), 0.004);
      let cov = smoothstep(0.5 - fw * 0.85, 0.5 + fw * 0.85, s.r);
      if (cov < 0.004) {
        discard;
      }

      // Combine sculpted 3D bevel normal with live physics surface deformation normal
      let bevelN = vec3<f32>((s.g - 0.5) * 2.0, -(s.b - 0.5) * 2.0, 1.0);
      let thickness = s.a;
      let physN = vec3<f32>(in.physNormal.x * 1.45, in.physNormal.y * 1.45, max(0.35, in.physNormal.z));
      let n = normalize(bevelN + vec3<f32>(physN.x, physN.y, 0.0) * 1.15);

      let isLight = u.visual.z > 0.5;
      let isStacked = u.bounds.w > 0.5;
      // Pack textTopV in bounds.w fractional part when desktop: bounds.w = stacked ? 1.0 : textTopV (0..0.49)
      var isForge = 0.0;
      if (isStacked) {
        isForge = smoothstep(u.visual.x - 0.01, u.visual.x + 0.01, in.uv.y);
      } else {
        let inTextBand = smoothstep(u.bounds.w - 0.01, u.bounds.w + 0.01, in.uv.y);
        isForge = inTextBand * smoothstep(u.visual.x - 0.01, u.visual.x + 0.01, in.uv.x);
      }

      // CrabForge palette elastomer base colors (Dark & Light)
      // "Crab": sculpted charcoal-alabaster / graphite | "Forge": sculpted amber-gold (#E0B050 / #C08A1E)
      let crabDark = vec3<f32>(0.86, 0.87, 0.90);
      let forgeDark = vec3<f32>(0.90, 0.69, 0.28);
      let crabLight = vec3<f32>(0.13, 0.135, 0.155);
      let forgeLight = vec3<f32>(0.76, 0.54, 0.11);

      let baseCol = select(
        mix(crabDark, forgeDark, isForge),
        mix(crabLight, forgeLight, isForge),
        isLight
      );

      // Studio lighting with subtle cursor-tracking specular key light
      let pOffset = select(vec2<f32>(0.0, 0.0), (u.pointer.xy - vec2<f32>(0.5)) * vec2<f32>(1.1, -1.1), u.interact.x > 0.01);
      let keyDir = normalize(vec3<f32>(-0.35 + pOffset.x * 0.55, 0.62 + pOffset.y * 0.55, 0.85));
      let rimDir = normalize(vec3<f32>(0.68, -0.45, 0.42));
      let viewDir = vec3<f32>(0.0, 0.0, 1.0);

      let ndotl = max(dot(n, keyDir), 0.0);
      let wrapDiff = clamp((dot(n, keyDir) + 0.42) / 1.42, 0.0, 1.0);

      // Crisp elastomer clearcoat specular + broader soft jelly sheen
      let halfKey = normalize(keyDir + viewDir);
      let specTight = pow(max(dot(n, halfKey), 0.0), 58.0);
      let specSoft = pow(max(dot(n, halfKey), 0.0), 14.0);

      let halfRim = normalize(rimDir + viewDir);
      let specRim = pow(max(dot(n, halfRim), 0.0), 22.0);
      let fresnel = pow(1.0 - clamp(dot(n, viewDir), 0.0, 1.0), 2.5);

      // Gelatinous interior translucency / thickness modulation
      let innerGlow = (0.35 + 0.65 * thickness) * (0.72 + 0.28 * wrapDiff);
      var col = baseCol * innerGlow;

      // Specular & clearcoat highlights
      let specTint = select(vec3<f32>(1.0, 0.97, 0.90), vec3<f32>(1.0, 0.99, 0.96), isLight);
      col += specTint * (specTight * 0.68 + specSoft * 0.16);

      // Subtle cobalt (#3B82F6) edge bounce & amber rim on bevels + elastic strain glint
      let cobaltRim = select(vec3<f32>(0.23, 0.51, 0.96), vec3<f32>(0.15, 0.39, 0.92), isLight);
      let amberRim = select(vec3<f32>(0.88, 0.69, 0.31), vec3<f32>(0.75, 0.54, 0.12), isLight);
      let rimColor = mix(cobaltRim, amberRim, 1.0 - isForge);
      col += rimColor * (fresnel * 0.42 + specRim * 0.24);

      // Subtle highlight when jelly is actively stretching / rippling
      let strainBoost = clamp(in.strain * 0.45 + max(0.0, in.liftZ) * 0.35, 0.0, 0.65);
      col += mix(amberRim, specTint, 0.55) * strainBoost * (0.18 + fresnel * 0.45);

      // Crisp inner-edge definition along the SDF contour
      let edgeLine = (1.0 - smoothstep(0.0, 0.24, thickness)) * 0.22;
      col = mix(col, rimColor, edgeLine * 0.5);

      return vec4<f32>(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)), cov);
    }
  `;

  function buildLatticeIndices(nx, ny) {
    const out = new Uint32Array((nx - 1) * (ny - 1) * 6);
    let k = 0;
    for (let y = 0; y < ny - 1; y++) {
      for (let x = 0; x < nx - 1; x++) {
        const i0 = y * nx + x;
        const i1 = i0 + 1;
        const i2 = i0 + nx;
        const i3 = i2 + 1;
        out[k++] = i0;
        out[k++] = i2;
        out[k++] = i1;
        out[k++] = i1;
        out[k++] = i2;
        out[k++] = i3;
      }
    }
    return out;
  }

  class CrabJellyHero {
    constructor(canvas, options = {}) {
      this.canvas = canvas;
      this.onBackend = options.onBackend || null;
      this.onPausedChange = options.onPausedChange || null;

      this.backend = "init";
      this.paused = reducedMotionQuery.matches;
      this.inView = true;
      this.docVisible = !document.hidden;
      this.rafId = 0;
      this.lastTs = 0;
      this.elapsed = 0;

      // Pointer & impulse state (in glyph-quad UV space 0..1)
      this.hovering = 0;
      this.targetHover = 0;
      this.ptrUv = [0.5, 0.5];
      this.prevPtrUv = [0.5, 0.5];
      this.ptrVel = [0, 0];
      this.pokeStrength = 0;
      this.pokeUv = [0.5, 0.5];

      // Layout bounds in NDC
      this.bounds = { halfW: 0.84, halfH: 0.42, centerY: 0.06, stacked: false };
      this.baked = null;
      this.uniforms = new Float32Array(20); // 5 * vec4<f32> = 80 bytes

      // WebGPU objects
      this.device = null;
      this.context = null;
      this.format = null;
      this.msaaTex = null;
      this.uniformBuf = null;
      this.stateA = null;
      this.stateB = null;
      this.indexBuf = null;
      this.indexCount = 0;
      this.compPipeline = null;
      this.compBGA = null;
      this.compBGB = null;
      this.bgPipeline = null;
      this.shadowPipeline = null;
      this.jellyPipeline = null;
      this.renderBG = null;
      this.glyphTex = null;
      this.glyphSampler = null;
      this.renderBGL = null;
      this._webgpuTouched = false;

      // 2D fallback physics state (36 x 12 lattice)
      this.ctx2d = null;
      this.fbNx = 36;
      this.fbNy = 12;
      this.fbDisp = new Float32Array(this.fbNx * this.fbNy * 3);
      this.fbVel = new Float32Array(this.fbNx * this.fbNy * 3);
      this.fbNext = new Float32Array(this.fbNx * this.fbNy * 3);

      this.logoImg = null;
      this._bindEvents();
      this._init();
    }

    async _init() {
      const [logo] = await Promise.all([
        loadLogoImage("assets/crabforge-logo.png"),
        document.fonts && document.fonts.ready ? document.fonts.ready.catch(() => {}) : Promise.resolve(),
      ]);
      this.logoImg = logo;
      const rect = this.canvas.getBoundingClientRect();
      const stacked = rect.width < 580;
      this.baked = bakeGlyphTexture(stacked, this.logoImg);

      const ok = await this._initWebGPU();
      if (!ok) {
        this._init2D();
      }
      this._resize();
      // Subtle entrance jelly bounce when motion is allowed
      if (!this.paused) {
        this.triggerPoke(0.5, 0.5, 0.85);
      }
      if (this.onBackend) this.onBackend(this.backend);
      this._startLoop();
    }

    async _initWebGPU() {
      if (!("gpu" in navigator) || !navigator.gpu) return false;
      try {
        const adapter = await navigator.gpu.requestAdapter({
          powerPreference: "high-performance",
        });
        if (!adapter) return false;
        const device = await adapter.requestDevice();
        const format = navigator.gpu.getPreferredCanvasFormat();
        this.device = device;
        this.format = format;

        device.pushErrorScope("validation");

        const compModule = device.createShaderModule({ code: WGSL_COMPUTE });
        const rendModule = device.createShaderModule({ code: WGSL_RENDER });

        this.uniformBuf = device.createBuffer({
          size: 80,
          usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
        });

        const zeroState = new Float32Array(NODE_COUNT * 8);
        this.stateA = device.createBuffer({
          size: zeroState.byteLength,
          usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST,
        });
        this.stateB = device.createBuffer({
          size: zeroState.byteLength,
          usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST,
        });
        device.queue.writeBuffer(this.stateA, 0, zeroState);
        device.queue.writeBuffer(this.stateB, 0, zeroState);

        const indices = buildLatticeIndices(NX, NY);
        this.indexCount = indices.length;
        this.indexBuf = device.createBuffer({
          size: indices.byteLength,
          usage: GPUBufferUsage.INDEX | GPUBufferUsage.COPY_DST,
        });
        device.queue.writeBuffer(this.indexBuf, 0, indices);

        const compBGL = device.createBindGroupLayout({
          entries: [
            { binding: 0, visibility: GPUShaderStage.COMPUTE, buffer: { type: "uniform" } },
            { binding: 1, visibility: GPUShaderStage.COMPUTE, buffer: { type: "read-only-storage" } },
            { binding: 2, visibility: GPUShaderStage.COMPUTE, buffer: { type: "storage" } },
          ],
        });

        this.compPipeline = device.createComputePipeline({
          layout: device.createPipelineLayout({ bindGroupLayouts: [compBGL] }),
          compute: { module: compModule, entryPoint: "csMain" },
        });

        this.compBGA = device.createBindGroup({
          layout: compBGL,
          entries: [
            { binding: 0, resource: { buffer: this.uniformBuf } },
            { binding: 1, resource: { buffer: this.stateA } },
            { binding: 2, resource: { buffer: this.stateB } },
          ],
        });

        this.compBGB = device.createBindGroup({
          layout: compBGL,
          entries: [
            { binding: 0, resource: { buffer: this.uniformBuf } },
            { binding: 1, resource: { buffer: this.stateB } },
            { binding: 2, resource: { buffer: this.stateA } },
          ],
        });

        this.renderBGL = device.createBindGroupLayout({
          entries: [
            { binding: 0, visibility: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT, buffer: { type: "uniform" } },
            { binding: 1, visibility: GPUShaderStage.VERTEX, buffer: { type: "read-only-storage" } },
            { binding: 2, visibility: GPUShaderStage.FRAGMENT, sampler: { type: "filtering" } },
            { binding: 3, visibility: GPUShaderStage.FRAGMENT, texture: { sampleType: "float" } },
          ],
        });

        const rendLayout = device.createPipelineLayout({ bindGroupLayouts: [this.renderBGL] });

        this.bgPipeline = device.createRenderPipeline({
          layout: rendLayout,
          vertex: { module: rendModule, entryPoint: "vsBg" },
          fragment: { module: rendModule, entryPoint: "fsBg", targets: [{ format }] },
          primitive: { topology: "triangle-list" },
          multisample: { count: 4 },
        });

        const alphaBlend = {
          color: { srcFactor: "src-alpha", dstFactor: "one-minus-src-alpha", operation: "add" },
          alpha: { srcFactor: "one", dstFactor: "one-minus-src-alpha", operation: "add" },
        };

        this.shadowPipeline = device.createRenderPipeline({
          layout: rendLayout,
          vertex: { module: rendModule, entryPoint: "vsShadow" },
          fragment: {
            module: rendModule,
            entryPoint: "fsShadow",
            targets: [{ format, blend: alphaBlend }],
          },
          primitive: { topology: "triangle-list" },
          multisample: { count: 4 },
        });

        this.jellyPipeline = device.createRenderPipeline({
          layout: rendLayout,
          vertex: { module: rendModule, entryPoint: "vsJelly" },
          fragment: {
            module: rendModule,
            entryPoint: "fsJelly",
            targets: [{ format, blend: alphaBlend }],
          },
          primitive: { topology: "triangle-list" },
          multisample: { count: 4 },
        });

        this.glyphSampler = device.createSampler({
          magFilter: "linear",
          minFilter: "linear",
          addressModeU: "clamp-to-edge",
          addressModeV: "clamp-to-edge",
        });

        this._uploadGlyphTexture();

        const validationErr = await device.popErrorScope();
        if (validationErr) return false;

        const context = this.canvas.getContext("webgpu");
        if (!context) return false;
        this.context = context;
        this._webgpuTouched = true;

        device.lost.then(() => {
          if (this.backend === "webgpu") this._fallbackTo2D();
        });

        this.backend = "webgpu";
        return true;
      } catch (_err) {
        return false;
      }
    }

    _uploadGlyphTexture() {
      if (!this.device || !this.baked) return;
      if (this.glyphTex) this.glyphTex.destroy();
      const { width, height, rgba } = this.baked;
      this.glyphTex = this.device.createTexture({
        size: [width, height],
        format: "rgba8unorm",
        usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
      });
      this.device.queue.writeTexture(
        { texture: this.glyphTex },
        rgba,
        { bytesPerRow: width * 4, rowsPerImage: height },
        [width, height]
      );
      this.renderBG = this.device.createBindGroup({
        layout: this.renderBGL,
        entries: [
          { binding: 0, resource: { buffer: this.uniformBuf } },
          { binding: 1, resource: { buffer: this.stateA } },
          { binding: 2, resource: this.glyphSampler },
          { binding: 3, resource: this.glyphTex.createView() },
        ],
      });
    }

    _init2D() {
      this.ctx2d = this.canvas.getContext("2d");
      this.backend = "canvas2d";
    }

    _fallbackTo2D() {
      this.device = null;
      this.context = null;
      if (this._webgpuTouched && this.canvas.parentNode) {
        const fresh = this.canvas.cloneNode(false);
        this.canvas.parentNode.replaceChild(fresh, this.canvas);
        if (this._ro) {
          this._ro.unobserve(this.canvas);
          this._ro.observe(fresh);
        }
        if (this._io) {
          this._io.unobserve(this.canvas);
          this._io.observe(fresh);
        }
        this.canvas = fresh;
        this._bindCanvasInput();
        this._webgpuTouched = false;
      }
      this._init2D();
      this._resize();
      if (this.onBackend) this.onBackend(this.backend);
    }

    _updateLayoutBounds() {
      const w = this.canvas.width || 1;
      const h = this.canvas.height || 1;
      const canvasAspect = w / h;
      const texAspect = this.baked ? this.baked.width / this.baked.height : 3.5;

      // Fit the sculpted crab logo + lettering generously while keeping room for bottom dock
      let halfW = this.baked && this.baked.stacked ? 0.88 : 0.82;
      let halfH = (halfW * canvasAspect) / texAspect;
      const maxHalfH = this.baked && this.baked.stacked ? 0.52 : 0.54;
      if (halfH > maxHalfH) {
        halfH = maxHalfH;
        halfW = (halfH * texAspect) / canvasAspect;
      }
      this.bounds = {
        halfW,
        halfH,
        centerY: this.baked && this.baked.stacked ? 0.22 : 0.16,
        stacked: Boolean(this.baked && this.baked.stacked),
      };
    }

    _resize() {
      const rect = this.canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = Math.max(1, Math.round(rect.width * dpr));
      const h = Math.max(1, Math.round(rect.height * dpr));

      // Rebake single-line vs stacked layout if crossing mobile breakpoint
      const wantStacked = rect.width > 0 && rect.width < 580;
      if (this.baked && this.baked.stacked !== wantStacked) {
        this.baked = bakeGlyphTexture(wantStacked, this.logoImg);
        this._tintCacheKey = null;
        if (this.backend === "webgpu") {
          this._uploadGlyphTexture();
        }
      }

      const sizeChanged = this.canvas.width !== w || this.canvas.height !== h;
      if (sizeChanged || (this.backend === "webgpu" && !this.msaaTex)) {
        this.canvas.width = w;
        this.canvas.height = h;
        if (this.backend === "webgpu" && this.device && this.context) {
          this.context.configure({
            device: this.device,
            format: this.format,
            alphaMode: "opaque",
          });
          if (this.msaaTex) this.msaaTex.destroy();
          this.msaaTex = this.device.createTexture({
            size: [w, h],
            sampleCount: 4,
            format: this.format,
            usage: GPUTextureUsage.RENDER_ATTACHMENT,
          });
        }
      }
      this._updateLayoutBounds();
      this.renderOnce(0);
    }

    _clientToGlyphUv(clientX, clientY) {
      const rect = this.canvas.getBoundingClientRect();
      const nx = ((clientX - rect.left) / Math.max(1, rect.width)) * 2 - 1;
      const ny = 1 - ((clientY - rect.top) / Math.max(1, rect.height)) * 2;
      const u = (nx / this.bounds.halfW) * 0.5 + 0.5;
      const v = 0.5 - ((ny - this.bounds.centerY) / this.bounds.halfH) * 0.5;
      return [u, v];
    }

    _bindCanvasInput() {
      const c = this.canvas;
      c.addEventListener("pointermove", (e) => {
        const [u, v] = this._clientToGlyphUv(e.clientX, e.clientY);
        const insidePad = u >= -0.18 && u <= 1.18 && v >= -0.35 && v <= 1.35;
        this.targetHover = insidePad ? 1.0 : 0.0;
        const dx = u - this.ptrUv[0];
        const dy = v - this.ptrUv[1];
        this.ptrVel[0] = Math.max(-0.22, Math.min(0.22, dx * 3.4));
        this.ptrVel[1] = Math.max(-0.22, Math.min(0.22, dy * 3.4));
        this.ptrUv[0] = u;
        this.ptrUv[1] = v;
        this._ensureFrame();
      });

      c.addEventListener("pointerleave", () => {
        this.targetHover = 0;
        this.ptrVel[0] = 0;
        this.ptrVel[1] = 0;
      });

      c.addEventListener("pointerdown", (e) => {
        const [u, v] = this._clientToGlyphUv(e.clientX, e.clientY);
        this.ptrUv[0] = u;
        this.ptrUv[1] = v;
        this.triggerPoke(u, v, 1.35);
      });

      c.addEventListener("keydown", (e) => {
        if (e.key === " " || e.key === "Enter") {
          e.preventDefault();
          this.triggerPoke(0.5, 0.5, 1.35);
        }
      });
    }

    _bindEvents() {
      this._bindCanvasInput();

      if ("ResizeObserver" in window) {
        this._ro = new ResizeObserver(() => this._resize());
        this._ro.observe(this.canvas);
      } else {
        window.addEventListener("resize", () => this._resize());
      }

      if ("IntersectionObserver" in window) {
        this._io = new IntersectionObserver(
          (entries) => {
            this.inView = entries[0] ? entries[0].isIntersecting : true;
            if (this.inView && this.docVisible) this._startLoop();
          },
          { threshold: 0.02 }
        );
        this._io.observe(this.canvas);
      }

      document.addEventListener("visibilitychange", () => {
        this.docVisible = !document.hidden;
        if (this.docVisible && this.inView) this._startLoop();
      });
    }

    triggerPoke(u, v, strength = 1.2) {
      this.pokeUv[0] = Math.max(0, Math.min(1, u));
      this.pokeUv[1] = Math.max(0, Math.min(1, v));
      this.pokeStrength = strength;
      this._ensureFrame();
    }

    setPaused(flag) {
      this.paused = Boolean(flag);
      if (!this.paused) this._startLoop();
      else this.renderOnce(0);
      if (this.onPausedChange) this.onPausedChange(this.paused);
    }

    resetJelly() {
      if (this.backend === "webgpu" && this.device && this.stateA && this.stateB) {
        const zero = new Float32Array(NODE_COUNT * 8);
        this.device.queue.writeBuffer(this.stateA, 0, zero);
        this.device.queue.writeBuffer(this.stateB, 0, zero);
      }
      this.fbDisp.fill(0);
      this.fbVel.fill(0);
      this.pokeStrength = 0;
      this.renderOnce(0);
    }

    _ensureFrame() {
      if (!this.rafId && this.inView && this.docVisible) {
        this._startLoop();
      }
    }

    _startLoop() {
      if (this.rafId) return;
      this.lastTs = performance.now();
      const tick = (ts) => {
        this.rafId = 0;
        if (!this.inView || !this.docVisible) return;

        const dt = Math.min(0.033, Math.max(0.004, (ts - this.lastTs) / 1000));
        this.lastTs = ts;
        this.elapsed += dt;

        // Smooth hover envelope and velocity decay
        this.hovering += (this.targetHover - this.hovering) * Math.min(1, dt * 14);
        this.ptrVel[0] *= Math.exp(-dt * 14);
        this.ptrVel[1] *= Math.exp(-dt * 14);

        this.renderOnce(dt);

        // Decay one-shot poke pulse rapidly after applying
        this.pokeStrength *= Math.exp(-dt * 20);
        if (this.pokeStrength < 0.005) this.pokeStrength = 0;

        if (!this.paused || this.hovering > 0.01 || this.pokeStrength > 0.005) {
          this.rafId = requestAnimationFrame(tick);
        }
      };
      this.rafId = requestAnimationFrame(tick);
    }

    _isLightTheme() {
      const attr = document.documentElement.getAttribute("data-theme");
      if (attr === "light") return true;
      if (attr === "dark") return false;
      return window.matchMedia("(prefers-color-scheme: light)").matches;
    }

    renderOnce(dt) {
      if (this.backend === "init" || !this.baked) return;
      if (this.backend === "webgpu") {
        this._renderWebGPU(dt);
      } else {
        this._render2D(dt);
      }
    }

    _renderWebGPU(dt) {
      if (!this.device || !this.context || !this.msaaTex || !this.renderBG) return;
      const w = this.canvas.width || 1;
      const h = this.canvas.height || 1;
      const isLight = this._isLightTheme() ? 1.0 : 0.0;

      const u = this.uniforms;
      const substeps = dt > 0 ? 2 : 0;
      const subDt = substeps > 0 ? dt / substeps : 0.008;

      u[0] = NX;
      u[1] = NY;
      u[2] = subDt;
      u[3] = this.elapsed;

      u[4] = this.ptrUv[0];
      u[5] = this.ptrUv[1];
      u[6] = this.ptrVel[0];
      u[7] = this.ptrVel[1];

      u[8] = this.hovering;
      u[9] = this.pokeStrength;
      u[10] = this.pokeUv[0];
      u[11] = this.pokeUv[1];

      u[12] = this.baked.splitVal;
      u[13] = w / h;
      u[14] = isLight;
      u[15] = this.paused ? 0.0 : 1.0;

      u[16] = this.bounds.halfW;
      u[17] = this.bounds.halfH;
      u[18] = this.bounds.centerY;
      u[19] = this.bounds.stacked ? 1.0 : (this.baked.textTopV || 0.0);

      this.device.queue.writeBuffer(this.uniformBuf, 0, u);

      try {
        const encoder = this.device.createCommandEncoder();

        // 1. GPU Compute Physics (2 substeps: stateA -> stateB -> stateA)
        if (substeps > 0) {
          const wgX = Math.ceil(NX / 8);
          const wgY = Math.ceil(NY / 8);

          const c1 = encoder.beginComputePass();
          c1.setPipeline(this.compPipeline);
          c1.setBindGroup(0, this.compBGA);
          c1.dispatchWorkgroups(wgX, wgY);
          c1.end();

          const c2 = encoder.beginComputePass();
          c2.setPipeline(this.compPipeline);
          c2.setBindGroup(0, this.compBGB);
          c2.dispatchWorkgroups(wgX, wgY);
          c2.end();
        }

        // 2. 4x MSAA Render Pass (Grid -> Displaced Depth Shadow -> Sculpted Jelly Mesh)
        const currentTex = this.context.getCurrentTexture();
        const pass = encoder.beginRenderPass({
          colorAttachments: [
            {
              view: this.msaaTex.createView(),
              resolveTarget: currentTex.createView(),
              clearValue: isLight > 0.5 ? { r: 1, g: 1, b: 1, a: 1 } : { r: 0.094, g: 0.094, b: 0.102, a: 1 },
              loadOp: "clear",
              storeOp: "discard",
            },
          ],
        });

        pass.setBindGroup(0, this.renderBG);

        pass.setPipeline(this.bgPipeline);
        pass.draw(3);

        pass.setIndexBuffer(this.indexBuf, "uint32");

        pass.setPipeline(this.shadowPipeline);
        pass.drawIndexed(this.indexCount);

        pass.setPipeline(this.jellyPipeline);
        pass.drawIndexed(this.indexCount);

        pass.end();
        this.device.queue.submit([encoder.finish()]);
      } catch (_err) {
        this._fallbackTo2D();
      }
    }

    // ---- Canvas 2D Fallback (mirrors the coupled spring lattice physics) ----
    _stepFallbackPhysics(dt) {
      if (dt <= 0) return;
      const nx = this.fbNx;
      const ny = this.fbNy;
      const disp = this.fbDisp;
      const vel = this.fbVel;
      const next = this.fbNext;
      const damp = Math.exp(-3.5 * dt);
      const aspectRatio = Math.max(0.5, this.bounds.halfW / Math.max(0.01, this.bounds.halfH));

      for (let iy = 0; iy < ny; iy++) {
        for (let ix = 0; ix < nx; ix++) {
          const i = (iy * nx + ix) * 3;
          const dx = disp[i], dy = disp[i + 1], dz = disp[i + 2];

          let fx = -dx * 46;
          let fy = -dy * 46;
          let fz = -dz * 46;

          const addNb = (ox, oy, k) => {
            const cx = Math.max(0, Math.min(nx - 1, ix + ox));
            const cy = Math.max(0, Math.min(ny - 1, iy + oy));
            const j = (cy * nx + cx) * 3;
            fx += (disp[j] - dx) * k;
            fy += (disp[j + 1] - dy) * k;
            fz += (disp[j + 2] - dz) * k;
          };
          addNb(-1, 0, 110);
          addNb(1, 0, 110);
          addNb(0, -1, 110);
          addNb(0, 1, 110);

          const u = ix / (nx - 1);
          const v = iy / (ny - 1);
          if (!this.paused) {
            fz += Math.sin(u * 7.2 - this.elapsed * 1.9 + v * 2.1) * 0.45;
          }
          if (this.hovering > 0.01) {
            const rx = (u - this.ptrUv[0]) * aspectRatio;
            const ry = v - this.ptrUv[1];
            const inf = Math.exp(-(rx * rx + ry * ry) * 14) * this.hovering;
            fx += this.ptrVel[0] * inf * 85;
            fy += this.ptrVel[1] * inf * 85;
            fz += inf * 6.0;
          }
          if (this.pokeStrength > 0.01) {
            const rx = (u - this.pokeUv[0]) * aspectRatio;
            const ry = v - this.pokeUv[1];
            const inf = Math.exp(-(rx * rx + ry * ry) * 11) * this.pokeStrength;
            fz += inf * 35.0;
          }

          vel[i] = (vel[i] + fx * dt) * damp;
          vel[i + 1] = (vel[i + 1] + fy * dt) * damp;
          vel[i + 2] = (vel[i + 2] + fz * dt) * damp;

          next[i] = Math.max(-0.14, Math.min(0.14, dx + vel[i] * dt));
          next[i + 1] = Math.max(-0.16, Math.min(0.16, dy + vel[i + 1] * dt));
          next[i + 2] = Math.max(-0.4, Math.min(0.5, dz + vel[i + 2] * dt));
        }
      }
      disp.set(next);
    }

    _getTinted2DSource(isLight) {
      const key = isLight ? "light" : "dark";
      if (this._tintCacheKey === key && this._tintCacheCanvas) {
        return this._tintCacheCanvas;
      }
      const src = this.baked.canvas2d;
      const c = document.createElement("canvas");
      c.width = src.width;
      c.height = src.height;
      const tctx = c.getContext("2d");
      tctx.drawImage(src, 0, 0);
      tctx.globalCompositeOperation = "source-in";
      tctx.fillStyle = isLight ? "#141416" : "#E6E6EC";
      tctx.fillRect(0, 0, c.width, c.height);
      tctx.globalCompositeOperation = "source-atop";
      tctx.fillStyle = isLight ? "#C08A1E" : "#E0B050";
      if (this.baked.stacked) {
        const sy = c.height * this.baked.splitVal;
        tctx.fillRect(0, sy, c.width, c.height - sy);
      } else {
        const sx = c.width * this.baked.splitVal;
        const ty = c.height * (this.baked.textTopV || 0);
        tctx.fillRect(sx, ty, c.width - sx, c.height - ty);
      }
      this._tintCacheKey = key;
      this._tintCacheCanvas = c;
      return c;
    }

    _render2D(dt) {
      const ctx = this.ctx2d;
      if (!ctx || !this.baked) return;
      this._stepFallbackPhysics(dt);

      const w = this.canvas.width;
      const h = this.canvas.height;
      const isLight = this._isLightTheme();

      ctx.fillStyle = isLight ? "#FFFFFF" : "#18181A";
      ctx.fillRect(0, 0, w, h);

      // Subtle architectural grid
      const step = Math.round(Math.min(w, h) * 0.11);
      ctx.strokeStyle = isLight ? "rgba(217,217,217,0.45)" : "rgba(51,51,56,0.45)";
      ctx.lineWidth = 1;
      ctx.beginPath();
      for (let x = (w * 0.5) % step; x < w; x += step) {
        ctx.moveTo(x, 0);
        ctx.lineTo(x, h);
      }
      for (let y = (h * 0.5) % step; y < h; y += step) {
        ctx.moveTo(0, y);
        ctx.lineTo(w, y);
      }
      ctx.stroke();

      // Draw warped lattice cells from tinted transparent "Crab Forge" canvas
      const boxW = this.bounds.halfW * w;
      const boxH = this.bounds.halfH * h;
      const originX = (w - boxW) * 0.5;
      const originY = h * (0.5 - this.bounds.centerY * 0.5) - boxH * 0.5;

      const nx = this.fbNx;
      const ny = this.fbNy;
      const src = this._getTinted2DSource(isLight);
      const sw = src.width / (nx - 1);
      const sh = src.height / (ny - 1);

      for (let iy = 0; iy < ny - 1; iy++) {
        for (let ix = 0; ix < nx - 1; ix++) {
          const i = (iy * nx + ix) * 3;
          const dx = this.fbDisp[i] * boxW * 0.72;
          const dy = this.fbDisp[i + 1] * boxH * 0.72;
          const dz = this.fbDisp[i + 2];
          const dw = (boxW / (nx - 1)) * (1 + dz * 0.12);
          const dh = (boxH / (ny - 1)) * (1 + dz * 0.12);
          const px = originX + (ix / (nx - 1)) * boxW + dx;
          const py = originY + (iy / (ny - 1)) * boxH + dy;

          ctx.drawImage(src, ix * sw, iy * sh, sw + 0.5, sh + 0.5, px, py, dw + 0.8, dh + 0.8);
        }
      }
    }
  }

  global.CrabJellyHero = CrabJellyHero;
})(window);
