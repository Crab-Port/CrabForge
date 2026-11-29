/* CrabForge full-viewport WebGPU Jelly-Physics "Crab Forge" hero renderer.
 * Tier 1: WebGPU Compute (@compute mass-spring-damper lattice) + 4x MSAA SDF render.
 * Tier 2: WebGL2 GPU continuous triangulated lattice + matching SDF satin-jelly shader.
 * Tier 3: Whole-glyph coupled spring squash-and-stretch Canvas 2D fallback (zero tiling).
 */

(function (global) {
  "use strict";

  const reducedMotionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");

  const NX = 64;
  const NY = 28;
  const NODE_COUNT = NX * NY;

  function loadLogoImage(src) {
    return new Promise((resolve) => {
      const img = new Image();
      img.onload = () => resolve(img);
      img.onerror = () => resolve(null);
      img.src = src;
    });
  }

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

    for (let x = 0; x < w; x++) {
      for (let y = 0; y < h; y++) f[y] = grid[y * w + x];
      edt1d(f, h, d, v, z);
      for (let y = 0; y < h; y++) grid[y * w + x] = d[y];
    }
    for (let y = 0; y < h; y++) {
      const row = y * w;
      for (let x = 0; x < w; x++) f[x] = grid[row + x];
      edt1d(f, w, d, v, z);
      for (let x = 0; x < w; x++) grid[row + x] = Math.sqrt(d[x]);
    }
  }

  // ---- Bake crisp high-res Crab logo + "Crab Forge" SDF + subtle modern edge chamfer ----
  function bakeGlyphTexture(stacked, logoImg) {
    const hasLogo = Boolean(logoImg && logoImg.naturalWidth > 0);
    const w = stacked ? 640 : 1280;
    const h = stacked ? (hasLogo ? 560 : 420) : (hasLogo ? 500 : 320);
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
        const logoSize = 180;
        ctx.drawImage(logoImg, (w - logoSize) * 0.5, 24, logoSize, logoSize);
        ctx.font = '800 148px "Inter", system-ui, sans-serif';
        ctx.fillText("Crab", w * 0.5, 294);
        ctx.fillText("Forge", w * 0.5, 450);
        textTopV = 0.41;
        splitVal = 0.67;
      } else {
        ctx.font = '800 162px "Inter", system-ui, sans-serif';
        ctx.fillText("Crab", w * 0.5, h * 0.30);
        ctx.fillText("Forge", w * 0.5, h * 0.72);
        splitVal = 0.51;
      }
    } else {
      if (hasLogo) {
        const logoSize = 192;
        ctx.drawImage(logoImg, (w - logoSize) * 0.5, 18, logoSize, logoSize);
        ctx.font = '800 206px "Inter", system-ui, sans-serif';
        const fullText = "Crab Forge";
        const totalW = ctx.measureText(fullText).width;
        const crabW = ctx.measureText("Crab ").width;
        const startX = (w - totalW) * 0.5;
        ctx.textAlign = "left";
        ctx.fillText(fullText, startX, 362);
        textTopV = 0.46;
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

    // Subtle modern chamfered edge (flat clean letter face, softly rounded rim)
    const bevelRadius = stacked ? 10.0 : 12.0;
    const heightMap = new Float32Array(n);
    const tmpMap = new Float32Array(n);
    for (let i = 0; i < n; i++) {
      const t = Math.min(1.0, dIn[i] / bevelRadius);
      // Smoothstep shoulder: gentle curvature only near the silhouette edge
      heightMap[i] = t * t * (3.0 - 2.0 * t);
    }

    const blurR = 2;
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

    const rgba = new Uint8Array(n * 4);
    const sdRange = 14.0;
    const slopeScale = 0.85;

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
        const len = Math.hypot(nx, ny, 1.0) || 1.0;
        nx /= len;
        ny /= len;

        const o = i * 4;
        rgba[o] = Math.round(sdNorm * 255);
        rgba[o + 1] = Math.round((0.5 + 0.5 * nx) * 255);
        rgba[o + 2] = Math.round((0.5 + 0.5 * ny) * 255);
        rgba[o + 3] = Math.round(heightMap[i] * 255);
      }
    }

    return { width: w, height: h, rgba, splitVal, textTopV, stacked, hasLogo };
  }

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

  // ---- WGSL Compute Shader (Tier 1: WebGPU) ----
  const WGSL_COMPUTE = /* wgsl */ `
    struct SimUniforms {
      grid: vec4<f32>,      // x: NX, y: NY, z: dt, w: time
      pointer: vec4<f32>,   // x: uvX, y: uvY, z: velX, w: velY
      interact: vec4<f32>,  // x: hovering, y: pokeStrength, z: pokeX, w: pokeY
      visual: vec4<f32>,    // x: splitVal, y: aspect, z: isLight, w: idleAmp
      bounds: vec4<f32>,    // x: halfW, y: halfH, z: centerY, w: stacked ? 1.0 : textTopV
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

      // Cohesive soft-body jelly springs: bouncy harmonic return + broad smooth wave propagation
      var force = -d * 46.0;

      let dL = sampleDisp(ix - 1, iy, nx, ny);
      let dR = sampleDisp(ix + 1, iy, nx, ny);
      let dU = sampleDisp(ix, iy - 1, nx, ny);
      let dD = sampleDisp(ix, iy + 1, nx, ny);
      force += ((dL + dR + dU + dD) - 4.0 * d) * 145.0;

      let dLU = sampleDisp(ix - 1, iy - 1, nx, ny);
      let dRU = sampleDisp(ix + 1, iy - 1, nx, ny);
      let dLD = sampleDisp(ix - 1, iy + 1, nx, ny);
      let dRD = sampleDisp(ix + 1, iy + 1, nx, ny);
      force += ((dLU + dRU + dLD + dRD) - 4.0 * d) * 72.0;

      let dL2 = sampleDisp(ix - 2, iy, nx, ny);
      let dR2 = sampleDisp(ix + 2, iy, nx, ny);
      let dU2 = sampleDisp(ix, iy - 2, nx, ny);
      let dD2 = sampleDisp(ix, iy + 2, nx, ny);
      force += ((dL2 + dR2 + dU2 + dD2) - 4.0 * d) * 32.0;

      // Gentle breathing float wave when active
      if (u.visual.w > 0.001) {
        let w1 = sin(uv.x * 5.4 - t * 1.65 + uv.y * 1.6);
        let w2 = cos(uv.x * 3.1 + t * 1.15 - uv.y * 2.4);
        force.z += (w1 * 0.65 + w2 * 0.35) * 0.42 * u.visual.w;
        force.y += cos(uv.x * 4.2 - t * 1.4) * 0.08 * u.visual.w;
      }

      // Broad, silky gelatinous hover brush: pulls smoothly with cursor motion + soft elastic lift
      let hover = u.interact.x;
      if (hover > 0.001) {
        let aspectRatio = max(0.5, u.bounds.x / max(0.01, u.bounds.y));
        var diff = uv - u.pointer.xy;
        diff.x *= aspectRatio;
        let r2 = dot(diff, diff);

        // Broad smooth footprint (~1.4 letters wide) so letters flex cohesively without pinching
        let influence = exp(-r2 * 5.2) * hover;
        let pVel = u.pointer.zw;
        let speed = min(length(pVel), 0.25);

        force.x += pVel.x * influence * 72.0;
        force.y += pVel.y * influence * 72.0;
        force.z += influence * (2.8 + speed * 22.0);
      }

      // Click / tap bouncy elastic ripple wave
      let poke = u.interact.y;
      if (poke > 0.001) {
        let aspectRatio = max(0.5, u.bounds.x / max(0.01, u.bounds.y));
        var pd = uv - u.interact.zw;
        pd.x *= aspectRatio;
        let pr2 = dot(pd, pd);
        let pr = sqrt(pr2);
        let pInf = exp(-pr2 * 5.0) * poke;
        let pDir = pd / max(pr, 0.12);
        force.x += pDir.x * pInf * 4.2;
        force.y += pDir.y * pInf * 4.2;
        force.z += pInf * 24.0;
      }

      // Underdamped jelly bounce (rings smoothly 3-4 cycles and settles cleanly)
      v += force * dt;
      v *= exp(-2.75 * dt);
      d += v * dt;

      d.x = clamp(d.x, -0.065, 0.065);
      d.y = clamp(d.y, -0.08, 0.08);
      d.z = clamp(d.z, -0.35, 0.45);

      let stretch = length(dR - dL) + length(dD - dU);
      let strain = clamp(stretch * 9.0 + abs(d.z) * 1.4, 0.0, 1.0);

      dst[idx].disp = vec4<f32>(d, strain);
      dst[idx].vel = vec4<f32>(v, 0.0);
    }
  `;

  // ---- WGSL Render Shader (Tier 1: WebGPU) ----
  const WGSL_RENDER = /* wgsl */ `
    struct SimUniforms {
      grid: vec4<f32>,
      pointer: vec4<f32>,
      interact: vec4<f32>,
      visual: vec4<f32>,    // x: splitVal, y: aspect, z: isLight, w: idleAmp
      bounds: vec4<f32>,    // x: halfW, y: halfH, z: centerY, w: stacked ? 1.0 : textTopV
    };

    struct Node {
      disp: vec4<f32>,
      vel: vec4<f32>,
    };

    @group(0) @binding(0) var<uniform> u: SimUniforms;
    @group(0) @binding(1) var<storage, read> nodes: array<Node>;
    @group(0) @binding(2) var glyphSampler: sampler;
    @group(0) @binding(3) var glyphTex: texture_2d<f32>;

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

      let coord = vec2<f32>((in.uv.x - 0.5) * u.visual.y, in.uv.y - 0.5);
      let spacing = 0.11;
      let cell = abs(fract(coord / spacing + 0.5) - 0.5) * spacing;
      let fw = max(fwidth(coord.x), 0.0012);
      let gridMask = max(
        1.0 - smoothstep(0.0, fw * 1.15, cell.x),
        1.0 - smoothstep(0.0, fw * 1.15, cell.y)
      );
      let radFade = smoothstep(0.92, 0.18, length(vec2<f32>(coord.x * 0.65, coord.y * 1.15)));
      return vec4<f32>(mix(baseCol, lineCol, gridMask * radFade * 0.55), 1.0);
    }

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

      let stepX = (2.0 * u.bounds.x) / f32(nx - 1);
      let stepY = (2.0 * u.bounds.y) / f32(ny - 1);
      let tanX = vec3<f32>(
        stepX * 2.0 + (dR.x - dL.x) * u.bounds.x * 2.0,
        -(dR.y - dL.y) * u.bounds.y * 2.0,
        (dR.z - dL.z) * 0.72
      );
      let tanUp = vec3<f32>(
        -(dD.x - dU.x) * u.bounds.x * 2.0,
        stepY * 2.0 + (dD.y - dU.y) * u.bounds.y * 2.0,
        -(dD.z - dU.z) * 0.72
      );
      let n = normalize(cross(tanX, tanUp));

      let zLift = cur.z;
      let zScale = 1.0 + zLift * 0.14;
      let localX = (uv.x * 2.0 - 1.0) * u.bounds.x;
      let localY = ((1.0 - uv.y) * 2.0 - 1.0) * u.bounds.y;

      var x = localX * zScale + cur.x * u.bounds.x * 1.35;
      var y = localY * zScale - cur.y * u.bounds.y * 1.35 + u.bounds.z;

      if (isShadow) {
        let drop = 0.014 + max(0.0, zLift) * 0.048;
        x += drop * 0.35 / max(0.7, u.visual.y);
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
      return vec4<f32>(0.02, 0.02, 0.03, select(0.28, 0.11, isLight) * alpha);
    }

    @vertex
    fn vsJelly(@builtin(vertex_index) vid: u32) -> MeshOut {
      return buildVertex(vid, false);
    }

    @fragment
    fn fsJelly(in: MeshOut) -> @location(0) vec4<f32> {
      let s = textureSample(glyphTex, glyphSampler, in.uv);
      let fw = max(fwidth(s.r), 0.004);
      let cov = smoothstep(0.5 - fw * 0.85, 0.5 + fw * 0.85, s.r);
      if (cov < 0.004) {
        discard;
      }

      // Clean modern satin typography at rest; dynamic liquid-jelly sheen appears as surface bends
      let bevelN = vec3<f32>((s.g - 0.5) * 1.3, -(s.b - 0.5) * 1.3, 1.0);
      let physBend = vec3<f32>(in.physNormal.x * 1.65, in.physNormal.y * 1.65, 0.0);
      let n = normalize(bevelN + physBend);

      let isLight = u.visual.z > 0.5;
      let isStacked = u.bounds.w > 0.5;
      var isForge = 0.0;
      if (isStacked) {
        isForge = smoothstep(u.visual.x - 0.01, u.visual.x + 0.01, in.uv.y);
      } else {
        let inTextBand = smoothstep(u.bounds.w - 0.01, u.bounds.w + 0.01, in.uv.y);
        isForge = inTextBand * smoothstep(u.visual.x - 0.01, u.visual.x + 0.01, in.uv.x);
      }

      let crabDark = vec3<f32>(0.92, 0.925, 0.945);
      let forgeDark = vec3<f32>(0.88, 0.69, 0.31);
      let crabLight = vec3<f32>(0.10, 0.105, 0.12);
      let forgeLight = vec3<f32>(0.75, 0.54, 0.12);

      let baseCol = select(
        mix(crabDark, forgeDark, isForge),
        mix(crabLight, forgeLight, isForge),
        isLight
      );

      // Subtle cursor-coupled specular light gliding over deformed jelly contours
      let pOffset = select(vec2<f32>(0.0, 0.0), (u.pointer.xy - vec2<f32>(0.5)) * vec2<f32>(1.2, -1.2), u.interact.x > 0.01);
      let keyDir = normalize(vec3<f32>(-0.28 + pOffset.x * 0.5, 0.55 + pOffset.y * 0.5, 0.92));
      let viewDir = vec3<f32>(0.0, 0.0, 1.0);
      let halfVec = normalize(keyDir + viewDir);

      let wrapDiff = clamp((dot(n, keyDir) + 0.65) / 1.65, 0.0, 1.0);
      let spec = pow(max(dot(n, halfVec), 0.0), 42.0);
      let sheen = pow(max(dot(n, halfVec), 0.0), 12.0);
      let fresnel = pow(1.0 - clamp(dot(n, viewDir), 0.0, 1.0), 2.4);

      // Clean luminous base (0.86..1.0) so letters never look muddied or balloon-darkened
      var col = baseCol * (0.86 + 0.14 * wrapDiff);

      // Satin clearcoat highlight intensifies organically with live elastic deformation
      let deformEnergy = clamp(in.strain * 0.75 + abs(in.liftZ) * 1.1, 0.0, 1.0);
      let specTint = vec3<f32>(1.0, 0.985, 0.94);
      col += specTint * (spec * (0.24 + 0.42 * deformEnergy) + sheen * (0.06 + 0.12 * deformEnergy));

      // Subtle CrabForge cobalt/amber rim glint along flexed edges
      let cobalt = select(vec3<f32>(0.23, 0.51, 0.96), vec3<f32>(0.15, 0.39, 0.92), isLight);
      let amber = select(vec3<f32>(0.88, 0.69, 0.31), vec3<f32>(0.75, 0.54, 0.12), isLight);
      let rimCol = mix(cobalt, amber, 1.0 - isForge);
      col += rimCol * fresnel * (0.20 + 0.35 * deformEnergy);

      return vec4<f32>(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)), cov);
    }
  `;

  // ---- GLSL ES 3.00 Shaders (Tier 2: WebGL2, identical continuous GPU mesh and satin SDF) ----
  const GLSL_BG_VS = `#version 300 es
    out vec2 vUv;
    void main() {
      vec2 pts[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
      vec2 p = pts[gl_VertexID];
      gl_Position = vec4(p, 0.0, 1.0);
      vUv = p * 0.5 + 0.5;
    }
  `;

  const GLSL_BG_FS = `#version 300 es
    precision highp float;
    in vec2 vUv;
    uniform vec4 uVisual; // x: splitVal, y: aspect, z: isLight, w: idleAmp
    out vec4 fragColor;
    void main() {
      bool isLight = uVisual.z > 0.5;
      vec3 baseCol = isLight ? vec3(1.0) : vec3(0.0941, 0.0941, 0.1020);
      vec3 lineCol = isLight ? vec3(0.885, 0.885, 0.90) : vec3(0.185, 0.188, 0.212);
      vec2 coord = vec2((vUv.x - 0.5) * uVisual.y, vUv.y - 0.5);
      float spacing = 0.11;
      vec2 cell = abs(fract(coord / spacing + 0.5) - 0.5) * spacing;
      float fw = max(fwidth(coord.x), 0.0012);
      float gridMask = max(1.0 - smoothstep(0.0, fw * 1.15, cell.x), 1.0 - smoothstep(0.0, fw * 1.15, cell.y));
      float radFade = smoothstep(0.92, 0.18, length(vec2(coord.x * 0.65, coord.y * 1.15)));
      fragColor = vec4(mix(baseCol, lineCol, gridMask * radFade * 0.55), 1.0);
    }
  `;

  const GLSL_MESH_VS = `#version 300 es
    layout(location = 0) in vec2 aUv;
    layout(location = 1) in vec4 aDisp; // xyz displacement, w strain
    layout(location = 2) in vec3 aNorm;

    uniform vec4 uBounds; // x: halfW, y: halfH, z: centerY, w: stacked ? 1.0 : textTopV
    uniform vec4 uVisual;
    uniform float uIsShadow;

    out vec2 vUv;
    out vec3 vNorm;
    out float vStrain;
    out float vLift;

    void main() {
      float zLift = aDisp.z;
      float zScale = 1.0 + zLift * 0.14;
      float localX = (aUv.x * 2.0 - 1.0) * uBounds.x;
      float localY = ((1.0 - aUv.y) * 2.0 - 1.0) * uBounds.y;

      float x = localX * zScale + aDisp.x * uBounds.x * 1.35;
      float y = localY * zScale - aDisp.y * uBounds.y * 1.35 + uBounds.z;

      if (uIsShadow > 0.5) {
        float drop = 0.014 + max(0.0, zLift) * 0.048;
        x += drop * 0.35 / max(0.7, uVisual.y);
        y -= drop;
      }

      gl_Position = vec4(x, y, 0.0, 1.0);
      vUv = aUv;
      vNorm = aNorm;
      vStrain = aDisp.w;
      vLift = zLift;
    }
  `;

  const GLSL_MESH_FS = `#version 300 es
    precision highp float;
    in vec2 vUv;
    in vec3 vNorm;
    in float vStrain;
    in float vLift;

    uniform sampler2D uGlyphTex;
    uniform vec4 uVisual;   // x: splitVal, y: aspect, z: isLight, w: idleAmp
    uniform vec4 uBounds;   // w: stacked ? 1.0 : textTopV
    uniform vec4 uPointer;  // x: uvX, y: uvY, z: hover, w: isShadow

    out vec4 fragColor;

    void main() {
      vec4 s = texture(uGlyphTex, vUv);
      if (uPointer.w > 0.5) {
        float alpha = smoothstep(0.42, 0.56, s.r);
        if (alpha < 0.005) discard;
        bool isLight = uVisual.z > 0.5;
        fragColor = vec4(0.02, 0.02, 0.03, (isLight ? 0.11 : 0.28) * alpha);
        return;
      }

      float fw = max(fwidth(s.r), 0.004);
      float cov = smoothstep(0.5 - fw * 0.85, 0.5 + fw * 0.85, s.r);
      if (cov < 0.004) discard;

      vec3 bevelN = vec3((s.g - 0.5) * 1.3, -(s.b - 0.5) * 1.3, 1.0);
      vec3 physBend = vec3(vNorm.x * 1.65, vNorm.y * 1.65, 0.0);
      vec3 n = normalize(bevelN + physBend);

      bool isLight = uVisual.z > 0.5;
      bool isStacked = uBounds.w > 0.5;
      float isForge = 0.0;
      if (isStacked) {
        isForge = smoothstep(uVisual.x - 0.01, uVisual.x + 0.01, vUv.y);
      } else {
        float inTextBand = smoothstep(uBounds.w - 0.01, uBounds.w + 0.01, vUv.y);
        isForge = inTextBand * smoothstep(uVisual.x - 0.01, uVisual.x + 0.01, vUv.x);
      }

      vec3 baseCol = isLight
        ? mix(vec3(0.10, 0.105, 0.12), vec3(0.75, 0.54, 0.12), isForge)
        : mix(vec3(0.92, 0.925, 0.945), vec3(0.88, 0.69, 0.31), isForge);

      vec2 pOffset = (uPointer.z > 0.01) ? (uPointer.xy - 0.5) * vec2(1.2, -1.2) : vec2(0.0);
      vec3 keyDir = normalize(vec3(-0.28 + pOffset.x * 0.5, 0.55 + pOffset.y * 0.5, 0.92));
      vec3 viewDir = vec3(0.0, 0.0, 1.0);
      vec3 halfVec = normalize(keyDir + viewDir);

      float wrapDiff = clamp((dot(n, keyDir) + 0.65) / 1.65, 0.0, 1.0);
      float spec = pow(max(dot(n, halfVec), 0.0), 42.0);
      float sheen = pow(max(dot(n, halfVec), 0.0), 12.0);
      float fresnel = pow(1.0 - clamp(dot(n, viewDir), 0.0, 1.0), 2.4);

      vec3 col = baseCol * (0.86 + 0.14 * wrapDiff);
      float deformEnergy = clamp(vStrain * 0.75 + abs(vLift) * 1.1, 0.0, 1.0);
      vec3 specTint = vec3(1.0, 0.985, 0.94);
      col += specTint * (spec * (0.24 + 0.42 * deformEnergy) + sheen * (0.06 + 0.12 * deformEnergy));

      vec3 cobalt = isLight ? vec3(0.15, 0.39, 0.92) : vec3(0.23, 0.51, 0.96);
      vec3 amber = isLight ? vec3(0.75, 0.54, 0.12) : vec3(0.88, 0.69, 0.31);
      vec3 rimCol = mix(cobalt, amber, 1.0 - isForge);
      col += rimCol * fresnel * (0.20 + 0.35 * deformEnergy);

      fragColor = vec4(clamp(col, 0.0, 1.0), cov);
    }
  `;

  function compileGLShader(gl, type, src) {
    const sh = gl.createShader(type);
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      gl.deleteShader(sh);
      return null;
    }
    return sh;
  }

  function createGLProgram(gl, vsSrc, fsSrc) {
    const vs = compileGLShader(gl, gl.VERTEX_SHADER, vsSrc);
    const fs = compileGLShader(gl, gl.FRAGMENT_SHADER, fsSrc);
    if (!vs || !fs) return null;
    const prog = gl.createProgram();
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.linkProgram(prog);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
      gl.deleteProgram(prog);
      return null;
    }
    return prog;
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

      this.hovering = 0;
      this.targetHover = 0;
      this.ptrUv = [0.5, 0.5];
      this.ptrVel = [0, 0];
      this.pokeStrength = 0;
      this.pokeUv = [0.5, 0.5];

      this.bounds = { halfW: 0.82, halfH: 0.48, centerY: 0.16, stacked: false };
      this.baked = null;
      this.logoImg = null;
      this.uniforms = new Float32Array(20);

      // WebGPU state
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
      this._boundContextType = null;

      // WebGL2 state + CPU-driven continuous lattice for WebGL2
      this.gl = null;
      this.glBgProg = null;
      this.glMeshProg = null;
      this.glBgVao = null;
      this.glMeshVao = null;
      this.glDispBuf = null;
      this.glNormBuf = null;
      this.glTex = null;
      this.cpuDisp = new Float32Array(NODE_COUNT * 4);
      this.cpuVel = new Float32Array(NODE_COUNT * 3);
      this.cpuNext = new Float32Array(NODE_COUNT * 4);
      this.cpuNorm = new Float32Array(NODE_COUNT * 3);

      // Whole-glyph spring bodies for Canvas 2D last-resort fallback (10 bodies: logo + "CrabForge")
      this.ctx2d = null;
      this.glyphBodies = Array.from({ length: 10 }, () => ({
        dx: 0, dy: 0, sx: 0, skew: 0, rot: 0,
        vx: 0, vy: 0, vsx: 0, vskew: 0, vrot: 0,
      }));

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
      const stacked = rect.width > 0 && rect.width < 580;
      this.baked = bakeGlyphTexture(stacked, this.logoImg);

      let ok = await this._initWebGPU();
      if (!ok) {
        ok = this._initWebGL2();
      }
      if (!ok) {
        this._init2D();
      }

      this._resize();
      if (!this.paused) {
        this.triggerPoke(0.5, 0.55, 0.9);
      }
      if (this.onBackend) this.onBackend(this.backend);
      this._startLoop();
    }

    _replaceCanvas() {
      if (!this._boundContextType || !this.canvas.parentNode) return;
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
      this._boundContextType = null;
    }

    // ---- Tier 1: WebGPU Compute + Render ----
    async _initWebGPU() {
      if (!("gpu" in navigator) || !navigator.gpu) return false;
      try {
        const adapter = await navigator.gpu.requestAdapter({ powerPreference: "high-performance" });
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
          fragment: { module: rendModule, entryPoint: "fsShadow", targets: [{ format, blend: alphaBlend }] },
          primitive: { topology: "triangle-list" },
          multisample: { count: 4 },
        });

        this.jellyPipeline = device.createRenderPipeline({
          layout: rendLayout,
          vertex: { module: rendModule, entryPoint: "vsJelly" },
          fragment: { module: rendModule, entryPoint: "fsJelly", targets: [{ format, blend: alphaBlend }] },
          primitive: { topology: "triangle-list" },
          multisample: { count: 4 },
        });

        this.glyphSampler = device.createSampler({
          magFilter: "linear",
          minFilter: "linear",
          addressModeU: "clamp-to-edge",
          addressModeV: "clamp-to-edge",
        });

        this._uploadWebGPUTexture();

        const validationErr = await device.popErrorScope();
        if (validationErr) return false;

        const context = this.canvas.getContext("webgpu");
        if (!context) return false;
        this.context = context;
        this._boundContextType = "webgpu";

        device.lost.then(() => {
          if (this.backend === "webgpu") this._fallbackFromWebGPU();
        });

        this.backend = "webgpu";
        return true;
      } catch (_err) {
        return false;
      }
    }

    _uploadWebGPUTexture() {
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

    _fallbackFromWebGPU() {
      this.device = null;
      this.context = null;
      this._replaceCanvas();
      if (!this._initWebGL2()) {
        this._init2D();
      }
      this._resize();
      if (this.onBackend) this.onBackend(this.backend);
    }

    // ---- Tier 2: WebGL2 Continuous GPU Mesh + Matching Satin SDF Shader ----
    _initWebGL2() {
      try {
        const gl = this.canvas.getContext("webgl2", {
          antialias: true,
          alpha: false,
          depth: false,
          stencil: false,
          powerPreference: "high-performance",
        });
        if (!gl) return false;

        const bgProg = createGLProgram(gl, GLSL_BG_VS, GLSL_BG_FS);
        const meshProg = createGLProgram(gl, GLSL_MESH_VS, GLSL_MESH_FS);
        if (!bgProg || !meshProg) return false;

        this.gl = gl;
        this.glBgProg = bgProg;
        this.glMeshProg = meshProg;
        this._boundContextType = "webgl2";

        this.glBgVao = gl.createVertexArray();
        this.glMeshVao = gl.createVertexArray();
        gl.bindVertexArray(this.glMeshVao);

        const uvs = new Float32Array(NODE_COUNT * 2);
        for (let y = 0; y < NY; y++) {
          for (let x = 0; x < NX; x++) {
            const idx = (y * NX + x) * 2;
            uvs[idx] = x / (NX - 1);
            uvs[idx + 1] = y / (NY - 1);
          }
        }
        const uvBuf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, uvBuf);
        gl.bufferData(gl.ARRAY_BUFFER, uvs, gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);

        this.glDispBuf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, this.glDispBuf);
        gl.bufferData(gl.ARRAY_BUFFER, this.cpuDisp, gl.DYNAMIC_DRAW);
        gl.enableVertexAttribArray(1);
        gl.vertexAttribPointer(1, 4, gl.FLOAT, false, 0, 0);

        this.glNormBuf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, this.glNormBuf);
        gl.bufferData(gl.ARRAY_BUFFER, this.cpuNorm, gl.DYNAMIC_DRAW);
        gl.enableVertexAttribArray(2);
        gl.vertexAttribPointer(2, 3, gl.FLOAT, false, 0, 0);

        const indices = buildLatticeIndices(NX, NY);
        this.indexCount = indices.length;
        const ibo = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ibo);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, indices, gl.STATIC_DRAW);
        gl.bindVertexArray(null);

        this.glTex = gl.createTexture();
        this._uploadWebGL2Texture();

        this.backend = "webgl2";
        return true;
      } catch (_err) {
        return false;
      }
    }

    _uploadWebGL2Texture() {
      if (!this.gl || !this.baked || !this.glTex) return;
      const gl = this.gl;
      gl.bindTexture(gl.TEXTURE_2D, this.glTex);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.texImage2D(
        gl.TEXTURE_2D,
        0,
        gl.RGBA8,
        this.baked.width,
        this.baked.height,
        0,
        gl.RGBA,
        gl.UNSIGNED_BYTE,
        this.baked.rgba
      );
    }

    // ---- Tier 3: Whole-Glyph Elastic Spring Canvas 2D Fallback (zero brick artifacts) ----
    _init2D() {
      if (this._boundContextType && this._boundContextType !== "2d") {
        this._replaceCanvas();
      }
      this.ctx2d = this.canvas.getContext("2d");
      this._boundContextType = "2d";
      this.backend = "canvas2d";
    }

    _updateLayoutBounds() {
      const w = this.canvas.width || 1;
      const h = this.canvas.height || 1;
      const canvasAspect = w / h;
      const texAspect = this.baked ? this.baked.width / this.baked.height : 2.56;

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

      const wantStacked = rect.width > 0 && rect.width < 580;
      if (this.baked && this.baked.stacked !== wantStacked) {
        this.baked = bakeGlyphTexture(wantStacked, this.logoImg);
        if (this.backend === "webgpu") this._uploadWebGPUTexture();
        else if (this.backend === "webgl2") this._uploadWebGL2Texture();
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
        const insidePad = u >= -0.22 && u <= 1.22 && v >= -0.35 && v <= 1.35;
        this.targetHover = insidePad ? 1.0 : 0.0;
        const dx = u - this.ptrUv[0];
        const dy = v - this.ptrUv[1];
        this.ptrVel[0] = Math.max(-0.24, Math.min(0.24, dx * 3.8));
        this.ptrVel[1] = Math.max(-0.24, Math.min(0.24, dy * 3.8));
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
          this.triggerPoke(0.5, 0.55, 1.35);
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

        this.hovering += (this.targetHover - this.hovering) * Math.min(1, dt * 14);
        this.ptrVel[0] *= Math.exp(-dt * 14);
        this.ptrVel[1] *= Math.exp(-dt * 14);

        this.renderOnce(dt);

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
      if (this.backend === "webgpu") this._renderWebGPU(dt);
      else if (this.backend === "webgl2") this._renderWebGL2(dt);
      else this._render2D(dt);
    }

    // ---- Render Tier 1: WebGPU ----
    _renderWebGPU(dt) {
      if (!this.device || !this.context || !this.msaaTex || !this.renderBG) return;
      const w = this.canvas.width || 1;
      const h = this.canvas.height || 1;
      const isLight = this._isLightTheme() ? 1.0 : 0.0;

      const substeps = dt > 0 ? 3 : 0;
      const subDt = substeps > 0 ? dt / substeps : 0.005;

      const u = this.uniforms;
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

        // Even number of substeps (4) guarantees final state always lands back in stateA
        if (substeps > 0) {
          const wgX = Math.ceil(NX / 8);
          const wgY = Math.ceil(NY / 8);
          // 2 pairs = 4 tiny substeps (super crisp & rock-stable)
          u[2] = dt / 4;
          this.device.queue.writeBuffer(this.uniformBuf, 0, u);
          for (let s = 0; s < 2; s++) {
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
        }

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
        this._fallbackFromWebGPU();
      }
    }

    // ---- Shared CPU Lattice Step for Tier 2 (WebGL2) ----
    _stepCpuLattice(dt) {
      if (dt <= 0) return;
      const substeps = 3;
      const subDt = dt / substeps;
      const damp = Math.exp(-2.75 * subDt);
      const disp = this.cpuDisp;
      const vel = this.cpuVel;
      const next = this.cpuNext;
      const aspectRatio = Math.max(0.5, this.bounds.halfW / Math.max(0.01, this.bounds.halfH));
      const idleAmp = this.paused ? 0.0 : 1.0;

      for (let step = 0; step < substeps; step++) {
        for (let iy = 0; iy < NY; iy++) {
          const yU = Math.max(0, iy - 1);
          const yD = Math.min(NY - 1, iy + 1);
          const yU2 = Math.max(0, iy - 2);
          const yD2 = Math.min(NY - 1, iy + 2);
          const v = iy / (NY - 1);

          for (let ix = 0; ix < NX; ix++) {
            const xL = Math.max(0, ix - 1);
            const xR = Math.min(NX - 1, ix + 1);
            const xL2 = Math.max(0, ix - 2);
            const xR2 = Math.min(NX - 1, ix + 2);
            const u = ix / (NX - 1);

            const nIdx = iy * NX + ix;
            const di = nIdx * 4;
            const vi = nIdx * 3;
            const dx = disp[di];
            const dy = disp[di + 1];
            const dz = disp[di + 2];

            const iL = (iy * NX + xL) * 4;
            const iR = (iy * NX + xR) * 4;
            const iU = (yU * NX + ix) * 4;
            const iD = (yD * NX + ix) * 4;
            const iLU = (yU * NX + xL) * 4;
            const iRU = (yU * NX + xR) * 4;
            const iLD = (yD * NX + xL) * 4;
            const iRD = (yD * NX + xR) * 4;
            const iL2 = (iy * NX + xL2) * 4;
            const iR2 = (iy * NX + xR2) * 4;
            const iU2 = (yU2 * NX + ix) * 4;
            const iD2 = (yD2 * NX + ix) * 4;

            let fx =
              -dx * 46 +
              (disp[iL] + disp[iR] + disp[iU] + disp[iD] - 4 * dx) * 145 +
              (disp[iLU] + disp[iRU] + disp[iLD] + disp[iRD] - 4 * dx) * 72 +
              (disp[iL2] + disp[iR2] + disp[iU2] + disp[iD2] - 4 * dx) * 32;
            let fy =
              -dy * 46 +
              (disp[iL + 1] + disp[iR + 1] + disp[iU + 1] + disp[iD + 1] - 4 * dy) * 145 +
              (disp[iLU + 1] + disp[iRU + 1] + disp[iLD + 1] + disp[iRD + 1] - 4 * dy) * 72 +
              (disp[iL2 + 1] + disp[iR2 + 1] + disp[iU2 + 1] + disp[iD2 + 1] - 4 * dy) * 32;
            let fz =
              -dz * 46 +
              (disp[iL + 2] + disp[iR + 2] + disp[iU + 2] + disp[iD + 2] - 4 * dz) * 145 +
              (disp[iLU + 2] + disp[iRU + 2] + disp[iLD + 2] + disp[iRD + 2] - 4 * dz) * 72 +
              (disp[iL2 + 2] + disp[iR2 + 2] + disp[iU2 + 2] + disp[iD2 + 2] - 4 * dz) * 32;

            if (idleAmp > 0.001) {
              const w1 = Math.sin(u * 5.4 - this.elapsed * 1.65 + v * 1.6);
              const w2 = Math.cos(u * 3.1 + this.elapsed * 1.15 - v * 2.4);
              fz += (w1 * 0.65 + w2 * 0.35) * 0.42;
              fy += Math.cos(u * 4.2 - this.elapsed * 1.4) * 0.08;
            }

            if (this.hovering > 0.001) {
              const rx = (u - this.ptrUv[0]) * aspectRatio;
              const ry = v - this.ptrUv[1];
              const inf = Math.exp(-(rx * rx + ry * ry) * 5.2) * this.hovering;
              const spd = Math.min(Math.hypot(this.ptrVel[0], this.ptrVel[1]), 0.25);
              fx += this.ptrVel[0] * inf * 72;
              fy += this.ptrVel[1] * inf * 72;
              fz += inf * (2.8 + spd * 22);
            }

            if (this.pokeStrength > 0.001) {
              const rx = (u - this.pokeUv[0]) * aspectRatio;
              const ry = v - this.pokeUv[1];
              const pr2 = rx * rx + ry * ry;
              const pr = Math.max(Math.sqrt(pr2), 0.12);
              const pInf = Math.exp(-pr2 * 5.0) * this.pokeStrength;
              fx += (rx / pr) * pInf * 4.2;
              fy += (ry / pr) * pInf * 4.2;
              fz += pInf * 24;
            }

            vel[vi] = (vel[vi] + fx * subDt) * damp;
            vel[vi + 1] = (vel[vi + 1] + fy * subDt) * damp;
            vel[vi + 2] = (vel[vi + 2] + fz * subDt) * damp;

            const nxVal = Math.max(-0.065, Math.min(0.065, dx + vel[vi] * subDt));
            const nyVal = Math.max(-0.08, Math.min(0.08, dy + vel[vi + 1] * subDt));
            const nzVal = Math.max(-0.35, Math.min(0.45, dz + vel[vi + 2] * subDt));

            const stX = Math.hypot(disp[iR] - disp[iL], disp[iR + 1] - disp[iL + 1], disp[iR + 2] - disp[iL + 2]);
            const stY = Math.hypot(disp[iD] - disp[iU], disp[iD + 1] - disp[iU + 1], disp[iD + 2] - disp[iU + 2]);

            next[di] = nxVal;
            next[di + 1] = nyVal;
            next[di + 2] = nzVal;
            next[di + 3] = Math.min(1.0, (stX + stY) * 9.0 + Math.abs(nzVal) * 1.4);
          }
        }
        disp.set(next);
      }

      // Compute smooth outward normals for WebGL2 vertex buffer
      const stepX = (2.0 * this.bounds.halfW) / (NX - 1);
      const stepY = (2.0 * this.bounds.halfH) / (NY - 1);
      const norm = this.cpuNorm;
      for (let iy = 0; iy < NY; iy++) {
        const yU = Math.max(0, iy - 1);
        const yD = Math.min(NY - 1, iy + 1);
        for (let ix = 0; ix < NX; ix++) {
          const xL = Math.max(0, ix - 1);
          const xR = Math.min(NX - 1, ix + 1);
          const iL = (iy * NX + xL) * 4;
          const iR = (iy * NX + xR) * 4;
          const iU = (yU * NX + ix) * 4;
          const iD = (yD * NX + ix) * 4;

          const tx0 = stepX * 2.0 + (disp[iR] - disp[iL]) * this.bounds.halfW * 2.0;
          const tx1 = -(disp[iR + 1] - disp[iL + 1]) * this.bounds.halfH * 2.0;
          const tx2 = (disp[iR + 2] - disp[iL + 2]) * 0.72;

          const tu0 = -(disp[iD] - disp[iU]) * this.bounds.halfW * 2.0;
          const tu1 = stepY * 2.0 + (disp[iD + 1] - disp[iU + 1]) * this.bounds.halfH * 2.0;
          const tu2 = -(disp[iD + 2] - disp[iU + 2]) * 0.72;

          let cx = tx1 * tu2 - tx2 * tu1;
          let cy = tx2 * tu0 - tx0 * tu2;
          let cz = tx0 * tu1 - tx1 * tu0;
          const cl = Math.hypot(cx, cy, cz) || 1;
          const ni = (iy * NX + ix) * 3;
          norm[ni] = cx / cl;
          norm[ni + 1] = cy / cl;
          norm[ni + 2] = cz / cl;
        }
      }
    }

    // ---- Render Tier 2: WebGL2 ----
    _renderWebGL2(dt) {
      const gl = this.gl;
      if (!gl || !this.baked) return;
      this._stepCpuLattice(dt);

      const w = this.canvas.width;
      const h = this.canvas.height;
      const isLight = this._isLightTheme() ? 1.0 : 0.0;
      const aspect = w / Math.max(1, h);
      const boundsW = this.bounds.stacked ? 1.0 : (this.baked.textTopV || 0.0);

      gl.viewport(0, 0, w, h);
      gl.disable(gl.BLEND);

      // 1. Background grid
      gl.useProgram(this.glBgProg);
      gl.uniform4f(
        gl.getUniformLocation(this.glBgProg, "uVisual"),
        this.baked.splitVal, aspect, isLight, this.paused ? 0 : 1
      );
      gl.bindVertexArray(this.glBgVao);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      // Upload updated dynamic lattice attributes
      gl.bindBuffer(gl.ARRAY_BUFFER, this.glDispBuf);
      gl.bufferSubData(gl.ARRAY_BUFFER, 0, this.cpuDisp);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.glNormBuf);
      gl.bufferSubData(gl.ARRAY_BUFFER, 0, this.cpuNorm);

      // 2. Shadow & Satin Jelly mesh passes
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.useProgram(this.glMeshProg);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.glTex);
      gl.uniform1i(gl.getUniformLocation(this.glMeshProg, "uGlyphTex"), 0);
      gl.uniform4f(
        gl.getUniformLocation(this.glMeshProg, "uBounds"),
        this.bounds.halfW, this.bounds.halfH, this.bounds.centerY, boundsW
      );
      gl.uniform4f(
        gl.getUniformLocation(this.glMeshProg, "uVisual"),
        this.baked.splitVal, aspect, isLight, this.paused ? 0 : 1
      );

      gl.bindVertexArray(this.glMeshVao);

      // Shadow
      gl.uniform1f(gl.getUniformLocation(this.glMeshProg, "uIsShadow"), 1.0);
      gl.uniform4f(
        gl.getUniformLocation(this.glMeshProg, "uPointer"),
        this.ptrUv[0], this.ptrUv[1], this.hovering, 1.0
      );
      gl.drawElements(gl.TRIANGLES, this.indexCount, gl.UNSIGNED_INT, 0);

      // Satin Jelly Text & Logo
      gl.uniform1f(gl.getUniformLocation(this.glMeshProg, "uIsShadow"), 0.0);
      gl.uniform4f(
        gl.getUniformLocation(this.glMeshProg, "uPointer"),
        this.ptrUv[0], this.ptrUv[1], this.hovering, 0.0
      );
      gl.drawElements(gl.TRIANGLES, this.indexCount, gl.UNSIGNED_INT, 0);
      gl.bindVertexArray(null);
    }

    // ---- Render Tier 3: Whole-Glyph Squash & Stretch Spring Canvas 2D (Zero Slicing) ----
    _render2D(dt) {
      const ctx = this.ctx2d;
      if (!ctx) return;
      const w = this.canvas.width;
      const h = this.canvas.height;
      const isLight = this._isLightTheme();
      const stacked = this.bounds.stacked;

      ctx.fillStyle = isLight ? "#FFFFFF" : "#18181A";
      ctx.fillRect(0, 0, w, h);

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

      const fontSize = Math.round(stacked ? Math.min(w * 0.22, h * 0.14) : Math.min(w * 0.13, h * 0.21));
      ctx.font = `800 ${fontSize}px "Inter", system-ui, sans-serif`;
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";

      // Layout whole-glyph centers (0 = logo, 1..4 = Crab, 5..9 = Forge)
      const chars = ["C", "r", "a", "b", "F", "o", "r", "g", "e"];
      const items = [];
      const logoSize = Math.round(fontSize * 0.92);
      const centerX = w * 0.5;

      if (stacked) {
        items.push({ kind: "logo", x: centerX, y: h * 0.20, u: 0.5, v: 0.2 });
        const drawRow = (word, startIdx, yPos, vVal, isGold) => {
          const widths = word.split("").map((ch) => ctx.measureText(ch).width);
          const tot = widths.reduce((a, b) => a + b, 0);
          let cx = centerX - tot * 0.5;
          word.split("").forEach((ch, idx) => {
            const mx = cx + widths[idx] * 0.5;
            items.push({ kind: "char", ch, x: mx, y: yPos, u: mx / w, v: vVal, isGold, bIdx: startIdx + idx });
            cx += widths[idx];
          });
        };
        drawRow("Crab", 1, h * 0.42, 0.52, false);
        drawRow("Forge", 5, h * 0.58, 0.78, true);
      } else {
        items.push({ kind: "logo", x: centerX, y: h * 0.25, u: 0.5, v: 0.22, bIdx: 0 });
        const spaceW = fontSize * 0.28;
        const widths = chars.map((ch) => ctx.measureText(ch).width);
        const tot = widths.reduce((a, b) => a + b, 0) + spaceW;
        let cx = centerX - tot * 0.5;
        chars.forEach((ch, idx) => {
          if (idx === 4) cx += spaceW;
          const mx = cx + widths[idx] * 0.5;
          items.push({ kind: "char", ch, x: mx, y: h * 0.50, u: mx / w, v: 0.72, isGold: idx >= 4, bIdx: idx + 1 });
          cx += widths[idx];
        });
      }

      // Step smooth whole-glyph spring physics (area-conserving squash/stretch + shear)
      if (dt > 0) {
        const damp = Math.exp(-3.2 * dt);
        for (let i = 0; i < items.length; i++) {
          const it = items[i];
          const b = this.glyphBodies[it.bIdx ?? i];
          let fx = -b.dx * 70;
          let fy = -b.dy * 70;
          let fsx = -b.sx * 85;
          let fsk = -b.skew * 75;
          let frot = -b.rot * 75;

          if (!this.paused) {
            fy += Math.sin(this.elapsed * 2.0 - i * 0.6) * 2.2;
          }
          if (this.hovering > 0.01) {
            const du = it.u - this.ptrUv[0];
            const dv = it.v - this.ptrUv[1];
            const inf = Math.exp(-(du * du * 7 + dv * dv * 7)) * this.hovering;
            fx += this.ptrVel[0] * inf * 90;
            fy += this.ptrVel[1] * inf * 90;
            fsx += inf * 6.5;
            fsk += this.ptrVel[0] * inf * 14;
            frot += this.ptrVel[0] * inf * 8;
          }
          if (this.pokeStrength > 0.01) {
            const du = it.u - this.pokeUv[0];
            const dv = it.v - this.pokeUv[1];
            const inf = Math.exp(-(du * du * 6 + dv * dv * 6)) * this.pokeStrength;
            fsx += inf * 24;
            fy -= inf * 26;
          }

          b.vx = (b.vx + fx * dt) * damp;
          b.vy = (b.vy + fy * dt) * damp;
          b.vsx = (b.vsx + fsx * dt) * damp;
          b.vskew = (b.vskew + fsk * dt) * damp;
          b.vrot = (b.vrot + frot * dt) * damp;

          b.dx = Math.max(-24, Math.min(24, b.dx + b.vx * dt));
          b.dy = Math.max(-24, Math.min(24, b.dy + b.vy * dt));
          b.sx = Math.max(-0.22, Math.min(0.28, b.sx + b.vsx * dt));
          b.skew = Math.max(-0.24, Math.min(0.24, b.skew + b.vskew * dt));
          b.rot = Math.max(-0.18, Math.min(0.18, b.rot + b.vrot * dt));
        }
      }

      // Draw each whole vector glyph / logo with zero slicing or brick seams
      for (let i = 0; i < items.length; i++) {
        const it = items[i];
        const b = this.glyphBodies[it.bIdx ?? i];
        const scaleX = 1 + b.sx;
        const scaleY = 1 / Math.max(0.76, scaleX); // volume-conserving squash & stretch

        ctx.save();
        ctx.translate(it.x + b.dx, it.y + b.dy);
        ctx.rotate(b.rot);
        ctx.transform(scaleX, 0, b.skew, scaleY, 0, 0);

        if (it.kind === "logo" && this.logoImg) {
          if (isLight) ctx.filter = "brightness(0)";
          ctx.drawImage(this.logoImg, -logoSize * 0.5, -logoSize * 0.5, logoSize, logoSize);
          ctx.filter = "none";
        } else if (it.kind === "char") {
          ctx.fillStyle = it.isGold
            ? (isLight ? "#C08A1E" : "#E0B050")
            : (isLight ? "#141416" : "#EAEAF0");
          ctx.fillText(it.ch, 0, 0);
        }
        ctx.restore();
      }
    }
  }

  global.CrabJellyHero = CrabJellyHero;
})(window);
