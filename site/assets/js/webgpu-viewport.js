/* CrabForge interactive WebGPU 3D viewport with high-DPI Canvas 2D fallback.
 * Uses only procedural neutral geometry (zero game assets).
 */

(function (global) {
  "use strict";

  const reducedMotionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");

  // ---- Minimal allocation-free 3D math (column-major for WGSL mat4x4<f32>) ----
  function perspectiveZO(out, fovy, aspect, near, far) {
    const f = 1.0 / Math.tan(fovy * 0.5);
    const nf = 1.0 / (near - far);
    out.fill(0);
    out[0] = f / aspect;
    out[5] = f;
    out[10] = far * nf;
    out[11] = -1.0;
    out[14] = far * near * nf;
    return out;
  }

  function lookAt(out, eye, target, up) {
    let zx = eye[0] - target[0];
    let zy = eye[1] - target[1];
    let zz = eye[2] - target[2];
    let len = Math.hypot(zx, zy, zz) || 1;
    zx /= len;
    zy /= len;
    zz /= len;

    let xx = up[1] * zz - up[2] * zy;
    let xy = up[2] * zx - up[0] * zz;
    let xz = up[0] * zy - up[1] * zx;
    len = Math.hypot(xx, xy, xz) || 1;
    xx /= len;
    xy /= len;
    xz /= len;

    const yx = zy * xz - zz * xy;
    const yy = zz * xx - zx * xz;
    const yz = zx * xy - zy * xx;

    out[0] = xx;
    out[1] = yx;
    out[2] = zx;
    out[3] = 0;
    out[4] = xy;
    out[5] = yy;
    out[6] = zy;
    out[7] = 0;
    out[8] = xz;
    out[9] = yz;
    out[10] = zz;
    out[11] = 0;
    out[12] = -(xx * eye[0] + xy * eye[1] + xz * eye[2]);
    out[13] = -(yx * eye[0] + yy * eye[1] + yz * eye[2]);
    out[14] = -(zx * eye[0] + zy * eye[1] + zz * eye[2]);
    out[15] = 1;
    return out;
  }

  function mulMat4(out, a, b) {
    for (let c = 0; c < 4; c++) {
      const b0 = b[c * 4];
      const b1 = b[c * 4 + 1];
      const b2 = b[c * 4 + 2];
      const b3 = b[c * 4 + 3];
      out[c * 4] = a[0] * b0 + a[4] * b1 + a[8] * b2 + a[12] * b3;
      out[c * 4 + 1] = a[1] * b0 + a[5] * b1 + a[9] * b2 + a[13] * b3;
      out[c * 4 + 2] = a[2] * b0 + a[6] * b1 + a[10] * b2 + a[14] * b3;
      out[c * 4 + 3] = a[3] * b0 + a[7] * b1 + a[11] * b2 + a[15] * b3;
    }
    return out;
  }

  function clamp(v, lo, hi) {
    return v < lo ? lo : v > hi ? hi : v;
  }

  // ---- Procedural neutral 3D mesh builder ----
  class MeshBuilder {
    constructor() {
      this.verts = []; // [x, y, z, nx, ny, nz, tint, group]
      this.indices = [];
      this.edges = []; // [x0,y0,z0,group, x1,y1,z1,group]
    }

    _pushVert(x, y, z, nx, ny, nz, tint, group) {
      const idx = this.verts.length / 8;
      this.verts.push(x, y, z, nx, ny, nz, tint, group);
      return idx;
    }

    _addQuad(p0, p1, p2, p3, tint, group) {
      const ux = p1[0] - p0[0], uy = p1[1] - p0[1], uz = p1[2] - p0[2];
      const vx = p2[0] - p0[0], vy = p2[1] - p0[1], vz = p2[2] - p0[2];
      let nx = uy * vz - uz * vy;
      let ny = uz * vx - ux * vz;
      let nz = ux * vy - uy * vx;
      const len = Math.hypot(nx, ny, nz) || 1;
      nx /= len;
      ny /= len;
      nz /= len;
      const i0 = this._pushVert(p0[0], p0[1], p0[2], nx, ny, nz, tint, group);
      const i1 = this._pushVert(p1[0], p1[1], p1[2], nx, ny, nz, tint, group);
      const i2 = this._pushVert(p2[0], p2[1], p2[2], nx, ny, nz, tint, group);
      const i3 = this._pushVert(p3[0], p3[1], p3[2], nx, ny, nz, tint, group);
      this.indices.push(i0, i1, i2, i0, i2, i3);
    }

    _addEdge(a, b, group) {
      this.edges.push(a[0], a[1], a[2], group, b[0], b[1], b[2], group);
    }

    addBox(cx, cy, cz, sx, sy, sz, group, tint, rx = 0, ry = 0, rz = 0) {
      const hx = sx * 0.5, hy = sy * 0.5, hz = sz * 0.5;
      const local = [
        [-hx, -hy, -hz],
        [hx, -hy, -hz],
        [hx, hy, -hz],
        [-hx, hy, -hz],
        [-hx, -hy, hz],
        [hx, -hy, hz],
        [hx, hy, hz],
        [-hx, hy, hz],
      ];
      const cxr = Math.cos(rx), sxr = Math.sin(rx);
      const cyr = Math.cos(ry), syr = Math.sin(ry);
      const czr = Math.cos(rz), szr = Math.sin(rz);

      const pts = local.map(([x, y, z]) => {
        let y1 = y * cxr - z * sxr;
        let z1 = y * sxr + z * cxr;
        let x2 = x * cyr + z1 * syr;
        let z2 = -x * syr + z1 * cyr;
        let x3 = x2 * czr - y1 * szr;
        let y3 = x2 * szr + y1 * czr;
        return [x3 + cx, y3 + cy, z2 + cz];
      });

      this._addQuad(pts[4], pts[5], pts[6], pts[7], tint, group); // +Z
      this._addQuad(pts[1], pts[0], pts[3], pts[2], tint, group); // -Z
      this._addQuad(pts[5], pts[1], pts[2], pts[6], tint, group); // +X
      this._addQuad(pts[0], pts[4], pts[7], pts[3], tint, group); // -X
      this._addQuad(pts[7], pts[6], pts[2], pts[3], tint, group); // +Y
      this._addQuad(pts[0], pts[1], pts[5], pts[4], tint, group); // -Y

      const edgePairs = [
        [0, 1], [1, 2], [2, 3], [3, 0],
        [4, 5], [5, 6], [6, 7], [7, 4],
        [0, 4], [1, 5], [2, 6], [3, 7],
      ];
      for (const [a, b] of edgePairs) {
        this._addEdge(pts[a], pts[b], group);
      }
    }

    addPrism(cx, cy, cz, rBottom, rTop, height, sides, group, tint) {
      const y0 = cy;
      const y1 = cy + height;
      const bot = [];
      const top = [];
      for (let i = 0; i < sides; i++) {
        const a = (i / sides) * Math.PI * 2 + Math.PI / sides;
        const ca = Math.cos(a), sa = Math.sin(a);
        bot.push([cx + ca * rBottom, y0, cz + sa * rBottom]);
        top.push([cx + ca * rTop, y1, cz + sa * rTop]);
      }

      for (let i = 0; i < sides; i++) {
        const j = (i + 1) % sides;
        this._addQuad(bot[i], bot[j], top[j], top[i], tint, group);
        this._addEdge(bot[i], bot[j], group);
        this._addEdge(top[i], top[j], group);
        this._addEdge(bot[i], top[i], group);
      }

      // Top cap
      if (rTop > 0.001) {
        const centerTop = this._pushVert(cx, y1, cz, 0, 1, 0, tint, group);
        for (let i = 0; i < sides; i++) {
          const j = (i + 1) % sides;
          const a = this._pushVert(top[i][0], top[i][1], top[i][2], 0, 1, 0, tint, group);
          const b = this._pushVert(top[j][0], top[j][1], top[j][2], 0, 1, 0, tint, group);
          this.indices.push(centerTop, b, a);
        }
      }

      // Bottom cap
      if (rBottom > 0.001) {
        const centerBot = this._pushVert(cx, y0, cz, 0, -1, 0, tint, group);
        for (let i = 0; i < sides; i++) {
          const j = (i + 1) % sides;
          const a = this._pushVert(bot[i][0], bot[i][1], bot[i][2], 0, -1, 0, tint, group);
          const b = this._pushVert(bot[j][0], bot[j][1], bot[j][2], 0, -1, 0, tint, group);
          this.indices.push(centerBot, a, b);
        }
      }
    }

    build(meta) {
      return {
        ...meta,
        verts: new Float32Array(this.verts),
        indices: new Uint32Array(this.indices),
        edges: new Float32Array(this.edges),
      };
    }
  }

  function createBenchMesh() {
    const b = new MeshBuilder();
    // Group 0: Slats (tint 0.85 warm wood tone), Group 1: Frame (tint 0.25 dark steel)
    const length = 2.4;
    // 5 seat slats
    for (let i = 0; i < 5; i++) {
      const z = -0.26 + i * 0.135;
      const y = 0.56 - i * 0.008;
      b.addBox(0, y, z, length, 0.042, 0.105, 0, 0.9, -0.06, 0, 0);
    }
    // 4 backrest slats
    for (let i = 0; i < 4; i++) {
      const y = 0.72 + i * 0.135;
      const z = -0.35 - i * 0.048;
      b.addBox(0, y, z, length, 0.105, 0.038, 0, 0.9, 0.26, 0, 0);
    }
    // Twin frame assemblies + center support
    const xs = [-0.94, 0, 0.94];
    for (let idx = 0; idx < xs.length; idx++) {
      const x = xs[idx];
      const isEnd = idx !== 1;
      // Front leg
      b.addBox(x, 0.28, 0.28, 0.065, 0.56, 0.065, 1, 0.25, 0.06, 0, 0);
      // Rear leg
      b.addBox(x, 0.28, -0.28, 0.065, 0.56, 0.065, 1, 0.25, -0.05, 0, 0);
      // Horizontal seat bearer
      b.addBox(x, 0.52, 0.0, 0.065, 0.06, 0.68, 1, 0.25, -0.06, 0, 0);
      // Lower cross brace
      b.addBox(x, 0.19, 0.0, 0.045, 0.045, 0.54, 1, 0.25, 0, 0, 0);
      // Backrest upright spine
      b.addBox(x, 0.88, -0.43, 0.06, 0.68, 0.055, 1, 0.25, 0.26, 0, 0);
      // Foot pads
      b.addBox(x, 0.02, 0.30, 0.12, 0.04, 0.12, 1, 0.35, 0, 0, 0);
      b.addBox(x, 0.02, -0.30, 0.12, 0.04, 0.12, 1, 0.35, 0, 0, 0);
      if (isEnd) {
        // Armrest upright & top rail
        b.addBox(x, 0.66, 0.27, 0.055, 0.24, 0.055, 1, 0.3, 0, 0, 0);
        b.addBox(x, 0.78, -0.04, 0.072, 0.042, 0.68, 1, 0.45, 0, 0, 0);
      }
    }
    // Longitudinal stretcher bar
    b.addBox(0, 0.22, -0.02, 1.92, 0.045, 0.045, 1, 0.25, 0, 0, 0);

    return b.build({
      id: "prop_bench_01",
      target: [0, 0.55, -0.05],
      distance: 4.1,
      yaw: 0.68,
      pitch: 0.34,
      groups: [
        { id: 0, label: "Slats" },
        { id: 1, label: "Frame" },
      ],
    });
  }

  function createLanternMesh() {
    const b = new MeshBuilder();
    // Group 0: Base & Column, Group 1: Lantern Housing
    b.addPrism(0, 0.0, 0, 0.42, 0.38, 0.12, 8, 0, 0.28);
    b.addPrism(0, 0.12, 0, 0.32, 0.24, 0.24, 8, 0, 0.34);
    b.addPrism(0, 0.36, 0, 0.14, 0.10, 1.25, 8, 0, 0.28);
    b.addPrism(0, 1.05, 0, 0.15, 0.15, 0.08, 8, 0, 0.5);
    b.addPrism(0, 1.61, 0, 0.18, 0.24, 0.10, 8, 0, 0.4);

    // Lantern housing (Group 1)
    b.addPrism(0, 1.71, 0, 0.14, 0.20, 0.42, 4, 1, 0.92);
    // 4 corner ribs
    const ribCoords = [
      [0.19, 0.19], [-0.19, 0.19], [0.19, -0.19], [-0.19, -0.19],
    ];
    for (const [rx, rz] of ribCoords) {
      b.addBox(rx, 1.93, rz, 0.036, 0.46, 0.036, 1, 0.25, 0, Math.PI * 0.25, 0);
    }
    // Roof cap + finial
    b.addPrism(0, 2.13, 0, 0.34, 0.06, 0.22, 4, 1, 0.32);
    b.addPrism(0, 2.35, 0, 0.06, 0.015, 0.18, 4, 1, 0.78);

    return b.build({
      id: "prop_lantern_02",
      target: [0, 1.15, 0],
      distance: 4.3,
      yaw: 0.52,
      pitch: 0.25,
      groups: [
        { id: 0, label: "Column" },
        { id: 1, label: "Housing" },
      ],
    });
  }

  function createWorldBlockMesh() {
    const b = new MeshBuilder();
    // Group 0: HD central block, Group 1: LOD middle blocks, Group 2: SLOD perimeter
    // Central stepped terrace & architectural courtyard (HD)
    b.addBox(0, 0.06, 0, 2.2, 0.12, 2.2, 0, 0.35);
    b.addBox(-0.48, 0.56, -0.35, 0.92, 0.88, 0.96, 0, 0.82);
    b.addBox(-0.48, 1.04, -0.35, 0.98, 0.08, 1.02, 0, 0.45);
    b.addBox(-0.48, 1.18, -0.35, 0.42, 0.20, 0.46, 0, 0.6);

    b.addBox(0.56, 0.38, 0.42, 0.76, 0.52, 0.82, 0, 0.75);
    b.addBox(0.56, 0.68, 0.42, 0.82, 0.07, 0.88, 0, 0.45);

    // Bridge walkway connecting center structures
    b.addBox(0.06, 0.44, 0.06, 0.70, 0.09, 0.28, 0, 0.92);
    // Colonnade pillars along +X plaza edge
    for (let i = 0; i < 4; i++) {
      b.addBox(0.92, 0.30, -0.78 + i * 0.32, 0.08, 0.36, 0.08, 0, 0.5);
    }
    b.addBox(0.92, 0.50, -0.30, 0.12, 0.06, 1.16, 0, 0.6);

    // LOD ring (Group 1)
    const lodBlocks = [
      [-1.85, 0.34, -0.65, 0.82, 0.68, 1.15],
      [-1.70, 0.22, 0.92, 0.95, 0.44, 0.76],
      [1.82, 0.44, -0.58, 0.78, 0.88, 0.94],
      [1.76, 0.26, 0.86, 0.86, 0.52, 0.82],
      [0.05, 0.28, -1.82, 1.42, 0.56, 0.74],
      [-0.18, 0.20, 1.76, 1.24, 0.40, 0.68],
    ];
    for (const [x, y, z, sx, sy, sz] of lodBlocks) {
      b.addBox(x, y, z, sx, sy, sz, 1, 0.52);
    }

    // SLOD outer silhouettes (Group 2)
    const slodBlocks = [
      [-2.95, 0.16, -1.95, 0.95, 0.32, 0.90],
      [2.85, 0.22, -2.05, 1.05, 0.44, 0.85],
      [-2.85, 0.14, 2.05, 1.10, 0.28, 0.78],
      [2.80, 0.18, 1.98, 0.92, 0.36, 0.86],
      [0.12, 0.15, -3.05, 1.65, 0.30, 0.65],
    ];
    for (const [x, y, z, sx, sy, sz] of slodBlocks) {
      b.addBox(x, y, z, sx, sy, sz, 2, 0.28);
    }

    return b.build({
      id: "block_grid_01",
      target: [0, 0.38, 0],
      distance: 6.4,
      yaw: 0.78,
      pitch: 0.48,
      groups: [
        { id: 0, label: "HD" },
        { id: 1, label: "LOD" },
        { id: 2, label: "SLOD" },
      ],
    });
  }

  function createMannequinMesh() {
    const b = new MeshBuilder();
    // Neutral geometric articulated mannequin on turntable
    // Group 0: Head, Group 1: Torso, Group 2: Limbs, Group 3: Base
    b.addPrism(0, 0.0, 0, 0.62, 0.58, 0.09, 12, 3, 0.30);
    b.addPrism(0, 0.09, 0, 0.48, 0.46, 0.05, 12, 3, 0.45);

    // Legs (Group 2)
    for (const side of [-1, 1]) {
      const x = side * 0.14;
      b.addBox(x, 0.19, 0.03, 0.11, 0.09, 0.23, 2, 0.38); // foot
      b.addPrism(x, 0.23, 0, 0.055, 0.072, 0.42, 6, 2, 0.62); // lower leg
      b.addBox(x, 0.67, 0.01, 0.09, 0.08, 0.09, 2, 0.88); // knee joint
      b.addPrism(x, 0.71, 0, 0.075, 0.095, 0.44, 6, 2, 0.62); // upper leg
    }

    // Torso (Group 1)
    b.addBox(0, 1.19, 0, 0.36, 0.18, 0.22, 1, 0.55); // pelvis
    b.addPrism(0, 1.28, 0, 0.14, 0.16, 0.14, 8, 1, 0.42); // waist
    b.addBox(0, 1.60, 0, 0.44, 0.38, 0.24, 1, 0.84); // chest
    b.addBox(0, 1.79, 0, 0.50, 0.08, 0.20, 1, 0.72); // shoulders

    // Arms (Group 2)
    for (const side of [-1, 1]) {
      const sx = side * 0.31;
      b.addBox(sx, 1.74, 0, 0.10, 0.10, 0.10, 2, 0.88); // shoulder joint
      b.addBox(sx + side * 0.03, 1.54, 0, 0.09, 0.30, 0.09, 2, 0.62, 0, 0, side * 0.10);
      b.addBox(sx + side * 0.05, 1.37, 0.01, 0.08, 0.08, 0.08, 2, 0.88); // elbow
      b.addBox(sx + side * 0.06, 1.19, 0.04, 0.08, 0.28, 0.08, 2, 0.62, -0.14, 0, 0);
    }

    // Head (Group 0)
    b.addPrism(0, 1.83, 0, 0.065, 0.06, 0.10, 8, 0, 0.48); // neck
    b.addPrism(0, 1.93, 0.01, 0.115, 0.125, 0.25, 8, 0, 0.90); // cranium

    return b.build({
      id: "rig_mannequin_01",
      target: [0, 1.12, 0],
      distance: 4.2,
      yaw: 0.48,
      pitch: 0.22,
      groups: [
        { id: 0, label: "Head" },
        { id: 1, label: "Torso" },
        { id: 2, label: "Limbs" },
        { id: 3, label: "Base" },
      ],
    });
  }

  function createGridLines(extent, step) {
    const out = [];
    for (let i = -extent; i <= extent; i++) {
      const p = i * step;
      const isAxisX = i === 0;
      // Line along X (kind 2 = Z=0 X-axis, kind 1 = normal grid)
      out.push(-extent * step, 0, p, isAxisX ? 2 : 1, extent * step, 0, p, isAxisX ? 2 : 1);
      // Line along Z (kind 3 = X=0 Z-axis, kind 1 = normal grid)
      out.push(p, 0, -extent * step, isAxisX ? 3 : 1, p, 0, extent * step, isAxisX ? 3 : 1);
    }
    return new Float32Array(out);
  }

  const MESHES = {
    prop_bench_01: createBenchMesh(),
    prop_lantern_02: createLanternMesh(),
    block_grid_01: createWorldBlockMesh(),
    rig_mannequin_01: createMannequinMesh(),
  };

  const GRID_LINES = createGridLines(8, 0.75);

  const TIME_PRESETS = {
    dawn: {
      lightDir: [0.82, 0.36, 0.44],
      keyColor: [0.95, 0.72, 0.50],
      rimColor: [0.88, 0.69, 0.31],
      ambient: 0.28,
      bgDark: [0.09, 0.095, 0.115],
      bgLight: [0.13, 0.135, 0.16],
    },
    day: {
      lightDir: [0.58, 0.76, 0.46],
      keyColor: [0.92, 0.94, 0.97],
      rimColor: [0.88, 0.69, 0.31],
      ambient: 0.34,
      bgDark: [0.078, 0.078, 0.086],
      bgLight: [0.118, 0.118, 0.133],
    },
    sunset: {
      lightDir: [-0.84, 0.32, 0.42],
      keyColor: [0.96, 0.66, 0.40],
      rimColor: [0.90, 0.66, 0.28],
      ambient: 0.24,
      bgDark: [0.095, 0.082, 0.086],
      bgLight: [0.135, 0.118, 0.125],
    },
    night: {
      lightDir: [0.35, 0.82, -0.45],
      keyColor: [0.52, 0.66, 0.90],
      rimColor: [0.38, 0.62, 0.96],
      ambient: 0.18,
      bgDark: [0.055, 0.06, 0.078],
      bgLight: [0.085, 0.092, 0.115],
    },
  };

  // ---- WGSL Shaders ----
  const WGSL_SHADER = /* wgsl */ `
    struct Uniforms {
      viewProj: mat4x4<f32>,
      eyePos: vec4<f32>,
      lightDir: vec4<f32>,
      params: vec4<f32>,    // x: mode (0 shaded, 1 wire, 2 normals), y: sweepY, z: sweepActive, w: ambient
      groupMask: vec4<f32>, // visibility for groups 0..3
      keyColor: vec4<f32>,
      rimColor: vec4<f32>,
      bgColor: vec4<f32>,
    };

    @group(0) @binding(0) var<uniform> u: Uniforms;

    struct MeshIn {
      @location(0) pos: vec3<f32>,
      @location(1) normal: vec3<f32>,
      @location(2) tint: f32,
      @location(3) grp: f32,
    };

    struct MeshOut {
      @builtin(position) clipPos: vec4<f32>,
      @location(0) worldPos: vec3<f32>,
      @location(1) normal: vec3<f32>,
      @location(2) tint: f32,
      @location(3) vis: f32,
    };

    fn groupVisible(g: f32) -> f32 {
      let gi = i32(round(g));
      if (gi == 0) { return u.groupMask.x; }
      if (gi == 1) { return u.groupMask.y; }
      if (gi == 2) { return u.groupMask.z; }
      return u.groupMask.w;
    }

    @vertex
    fn vsMesh(in: MeshIn) -> MeshOut {
      var out: MeshOut;
      let vis = groupVisible(in.grp);
      if (vis < 0.5) {
        out.clipPos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
        out.worldPos = vec3<f32>(0.0);
        out.normal = vec3<f32>(0.0, 1.0, 0.0);
        out.tint = 0.0;
        out.vis = 0.0;
        return out;
      }
      out.clipPos = u.viewProj * vec4<f32>(in.pos, 1.0);
      out.worldPos = in.pos;
      out.normal = normalize(in.normal);
      out.tint = in.tint;
      out.vis = 1.0;
      return out;
    }

    @fragment
    fn fsMesh(in: MeshOut) -> @location(0) vec4<f32> {
      if (in.vis < 0.5) {
        discard;
      }
      let mode = u.params.x;
      let n = normalize(in.normal);

      // Wireframe depth-occlusion pass
      if (mode > 0.5 && mode < 1.5) {
        return vec4<f32>(u.bgColor.rgb * 1.12, 1.0);
      }

      // Normals inspection pass
      if (mode >= 1.5) {
        let nc = n * 0.5 + vec3<f32>(0.5);
        return vec4<f32>(nc, 1.0);
      }

      // Shaded studio + rim lighting pass
      let l = normalize(u.lightDir.xyz);
      let v = normalize(u.eyePos.xyz - in.worldPos);
      let ndotl = max(dot(n, l), 0.0);
      let backFill = max(dot(n, normalize(vec3<f32>(-l.x, 0.42, -l.z))), 0.0) * 0.34;
      let hemi = n.y * 0.5 + 0.5;
      let rim = pow(1.0 - max(dot(n, v), 0.0), 2.4);

      // Surface albedo from neutral gunmetal to warm timber/stone
      let darkMat = vec3<f32>(0.24, 0.26, 0.30);
      let lightMat = vec3<f32>(0.70, 0.65, 0.56);
      let albedo = mix(darkMat, lightMat, in.tint);

      let ambientTerm = mix(vec3<f32>(0.15, 0.16, 0.20), vec3<f32>(0.32, 0.34, 0.38), hemi) * (u.params.w * 2.3);
      var col = albedo * (ambientTerm + u.keyColor.rgb * ndotl * 0.92 + vec3<f32>(0.50, 0.66, 0.92) * backFill);
      col += u.rimColor.rgb * rim * 0.28;

      // Subtle carve reveal highlight band on mesh switch
      if (u.params.z > 0.01) {
        let dist = abs(in.worldPos.y - u.params.y);
        let band = smoothstep(0.14, 0.0, dist) * u.params.z;
        col += vec3<f32>(0.88, 0.69, 0.31) * band * 0.55;
      }

      // Subtle vertical ground-fog blend
      let distCam = length(in.worldPos - u.eyePos.xyz);
      let fog = clamp((distCam - 9.0) / 14.0, 0.0, 0.45);
      col = mix(col, u.bgColor.rgb, fog);

      return vec4<f32>(col, 1.0);
    }

    struct LineIn {
      @location(0) pos: vec3<f32>,
      @location(1) kind: f32,
    };

    struct LineOut {
      @builtin(position) clipPos: vec4<f32>,
      @location(0) worldPos: vec3<f32>,
      @location(1) kind: f32,
      @location(2) vis: f32,
    };

    @vertex
    fn vsEdge(in: LineIn) -> LineOut {
      var out: LineOut;
      let vis = groupVisible(in.kind);
      if (vis < 0.5) {
        out.clipPos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
        out.worldPos = vec3<f32>(0.0);
        out.kind = 0.0;
        out.vis = 0.0;
        return out;
      }
      var clip = u.viewProj * vec4<f32>(in.pos, 1.0);
      // Slight depth bias so wireframe edges sit cleanly in front of coplanar triangles
      clip.z -= 0.00045 * clip.w;
      out.clipPos = clip;
      out.worldPos = in.pos;
      out.kind = in.kind;
      out.vis = 1.0;
      return out;
    }

    @fragment
    fn fsEdge(in: LineOut) -> @location(0) vec4<f32> {
      if (in.vis < 0.5) {
        discard;
      }
      let mode = u.params.x;
      var col = vec3<f32>(0.88, 0.69, 0.31); // #E0B050 gold wireframe in wireframe mode
      var alpha = 0.85;
      if (mode < 0.5) {
        // Subtle crisp structural outline in shaded mode
        col = vec3<f32>(0.88, 0.69, 0.31);
        alpha = 0.24;
      } else if (mode >= 1.5) {
        col = vec3<f32>(0.92, 0.94, 0.98);
        alpha = 0.22;
      }
      if (u.params.z > 0.01) {
        let band = smoothstep(0.22, 0.0, abs(in.worldPos.y - u.params.y)) * u.params.z;
        alpha = clamp(alpha + band * 0.7, 0.0, 1.0);
      }
      return vec4<f32>(col, alpha);
    }

    @vertex
    fn vsGrid(in: LineIn) -> LineOut {
      var out: LineOut;
      out.clipPos = u.viewProj * vec4<f32>(in.pos, 1.0);
      out.worldPos = in.pos;
      out.kind = in.kind;
      out.vis = 1.0;
      return out;
    }

    @fragment
    fn fsGrid(in: LineOut) -> @location(0) vec4<f32> {
      let r = length(in.worldPos.xz);
      let fade = smoothstep(6.2, 1.4, r);
      if (fade <= 0.01) {
        discard;
      }
      var col = vec3<f32>(0.26, 0.27, 0.30);
      var alpha = 0.55 * fade;
      if (in.kind > 1.5 && in.kind < 2.5) {
        col = vec3<f32>(0.88, 0.69, 0.31); // X axis amber
        alpha = 0.50 * fade;
      } else if (in.kind >= 2.5) {
        col = vec3<f32>(0.23, 0.51, 0.96); // Z axis cobalt
        alpha = 0.50 * fade;
      }
      return vec4<f32>(col, alpha);
    }
    @vertex
    fn vsWater(in: LineIn) -> LineOut {
      var out: LineOut;
      out.clipPos = u.viewProj * vec4<f32>(in.pos, 1.0);
      out.worldPos = in.pos;
      out.kind = in.kind;
      out.vis = 1.0;
      return out;
    }

    @fragment
    fn fsWater(in: LineOut) -> @location(0) vec4<f32> {
      let r = length(in.worldPos.xz);
      let fade = smoothstep(5.6, 2.0, r);
      return vec4<f32>(0.16, 0.42, 0.88, 0.24 * fade);
    }
  `;

  // ---- Main Viewport Controller ----
  class CrabViewport {
    constructor(canvas, options = {}) {
      this.canvas = canvas;
      this.meshId = options.mesh || "prop_bench_01";
      this.mode = options.mode || "shaded"; // shaded | wireframe | normals
      this.timeOfDay = options.timeOfDay || "day";
      this.showWater = Boolean(options.showWater);
      this.autoSpin = options.autoSpin !== false && !reducedMotionQuery.matches;
      this.onBackend = options.onBackend || null;
      this.onStateChange = options.onStateChange || null;

      this.groupMask = [1, 1, 1, 1];
      this.mesh = MESHES[this.meshId] || MESHES.prop_bench_01;

      this.yaw = this.mesh.yaw;
      this.pitch = this.mesh.pitch;
      this.distance = this.mesh.distance;
      this.targetYaw = this.yaw;
      this.targetPitch = this.pitch;
      this.targetDistance = this.distance;
      this.target = [...this.mesh.target];

      this.sweepTime = 1.0;
      this.backend = "init";
      this.inView = true;
      this.docVisible = !document.hidden;
      this.dragging = false;
      this.lastPointer = [0, 0];
      this.rafId = 0;
      this.lastTs = 0;

      // Pre-allocated math buffers
      this.projMat = new Float32Array(16);
      this.viewMat = new Float32Array(16);
      this.vpMat = new Float32Array(16);
      this.eyePos = [0, 0, 0];
      this.uniformData = new Float32Array(44); // 16 + 4*7 = 44 floats = 176 bytes

      // WebGPU state
      this.device = null;
      this.context = null;
      this.format = null;
      this.msaaTexture = null;
      this.depthTexture = null;
      this.uniformBuffer = null;
      this.bindGroup = null;
      this.meshPipeline = null;
      this.edgePipeline = null;
      this.gridPipeline = null;
      this.gridBuf = null;
      this.gpuMeshes = {};
      this.ctx2d = null;

      this._bindEvents();
      this._init();
    }

    async _init() {
      const ok = await this._initWebGPU();
      if (!ok) {
        this._init2D();
      }
      this._resize();
      if (this.onBackend) {
        this.onBackend(this.backend);
      }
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
        const module = device.createShaderModule({ code: WGSL_SHADER });

        this.uniformBuffer = device.createBuffer({
          size: 176,
          usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
        });

        const bindGroupLayout = device.createBindGroupLayout({
          entries: [
            {
              binding: 0,
              visibility: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT,
              buffer: { type: "uniform" },
            },
          ],
        });

        this.bindGroup = device.createBindGroup({
          layout: bindGroupLayout,
          entries: [{ binding: 0, resource: { buffer: this.uniformBuffer } }],
        });

        const pipelineLayout = device.createPipelineLayout({
          bindGroupLayouts: [bindGroupLayout],
        });

        this.meshPipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: {
            module,
            entryPoint: "vsMesh",
            buffers: [
              {
                arrayStride: 32,
                attributes: [
                  { shaderLocation: 0, offset: 0, format: "float32x3" },
                  { shaderLocation: 1, offset: 12, format: "float32x3" },
                  { shaderLocation: 2, offset: 24, format: "float32" },
                  { shaderLocation: 3, offset: 28, format: "float32" },
                ],
              },
            ],
          },
          fragment: {
            module,
            entryPoint: "fsMesh",
            targets: [{ format }],
          },
          primitive: {
            topology: "triangle-list",
            cullMode: "none",
          },
          depthStencil: {
            format: "depth24plus",
            depthWriteEnabled: true,
            depthCompare: "less",
          },
          multisample: { count: 4 },
        });

        const blendState = {
          color: {
            srcFactor: "src-alpha",
            dstFactor: "one-minus-src-alpha",
            operation: "add",
          },
          alpha: {
            srcFactor: "one",
            dstFactor: "one-minus-src-alpha",
            operation: "add",
          },
        };

        this.edgePipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: {
            module,
            entryPoint: "vsEdge",
            buffers: [
              {
                arrayStride: 16,
                attributes: [
                  { shaderLocation: 0, offset: 0, format: "float32x3" },
                  { shaderLocation: 1, offset: 12, format: "float32" },
                ],
              },
            ],
          },
          fragment: {
            module,
            entryPoint: "fsEdge",
            targets: [{ format, blend: blendState }],
          },
          primitive: { topology: "line-list" },
          depthStencil: {
            format: "depth24plus",
            depthWriteEnabled: false,
            depthCompare: "less-equal",
          },
          multisample: { count: 4 },
        });

        this.gridPipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: {
            module,
            entryPoint: "vsGrid",
            buffers: [
              {
                arrayStride: 16,
                attributes: [
                  { shaderLocation: 0, offset: 0, format: "float32x3" },
                  { shaderLocation: 1, offset: 12, format: "float32" },
                ],
              },
            ],
          },
          fragment: {
            module,
            entryPoint: "fsGrid",
            targets: [{ format, blend: blendState }],
          },
          primitive: { topology: "line-list" },
          depthStencil: {
            format: "depth24plus",
            depthWriteEnabled: false,
            depthCompare: "less-equal",
          },
          multisample: { count: 4 },
        });

        this.waterPipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: {
            module,
            entryPoint: "vsWater",
            buffers: [
              {
                arrayStride: 16,
                attributes: [
                  { shaderLocation: 0, offset: 0, format: "float32x3" },
                  { shaderLocation: 1, offset: 12, format: "float32" },
                ],
              },
            ],
          },
          fragment: {
            module,
            entryPoint: "fsWater",
            targets: [{ format, blend: blendState }],
          },
          primitive: { topology: "triangle-list", cullMode: "none" },
          depthStencil: {
            format: "depth24plus",
            depthWriteEnabled: false,
            depthCompare: "less-equal",
          },
          multisample: { count: 4 },
        });

        const waterQuad = new Float32Array([
          -4.2, 0.08, -4.2, 1,
           4.2, 0.08, -4.2, 1,
           4.2, 0.08,  4.2, 1,
          -4.2, 0.08, -4.2, 1,
           4.2, 0.08,  4.2, 1,
          -4.2, 0.08,  4.2, 1,
        ]);
        this.waterBuf = this._makeBuffer(waterQuad, GPUBufferUsage.VERTEX);
        this.gridBuf = this._makeBuffer(GRID_LINES, GPUBufferUsage.VERTEX);
        for (const [id, m] of Object.entries(MESHES)) {
          this.gpuMeshes[id] = {
            vbuf: this._makeBuffer(m.verts, GPUBufferUsage.VERTEX),
            ibuf: this._makeBuffer(m.indices, GPUBufferUsage.INDEX),
            ebuf: this._makeBuffer(m.edges, GPUBufferUsage.VERTEX),
            icount: m.indices.length,
            ecount: m.edges.length / 4,
          };
        }

        const validationErr = await device.popErrorScope();
        if (validationErr) return false;

        const context = this.canvas.getContext("webgpu");
        if (!context) return false;
        this.context = context;
        this._webgpuTouched = true;

        device.lost.then(() => {
          if (this.backend === "webgpu") {
            this._fallbackTo2D();
          }
        });

        this.backend = "webgpu";
        return true;
      } catch (_err) {
        return false;
      }
    }

    _fallbackTo2D() {
      this.device = null;
      this.context = null;
      if (this._webgpuTouched && this.canvas.parentNode) {
        // HTML spec forbids calling getContext("2d") on a canvas already bound to webgpu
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

    _makeBuffer(typedArray, usage) {
      const size = Math.ceil(typedArray.byteLength / 4) * 4;
      const buf = this.device.createBuffer({
        size,
        usage: usage | GPUBufferUsage.COPY_DST,
      });
      this.device.queue.writeBuffer(buf, 0, typedArray);
      return buf;
    }

    _init2D() {
      this.ctx2d = this.canvas.getContext("2d");
      this.backend = "canvas2d";
    }

    _resize() {
      const rect = this.canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = Math.max(1, Math.round(rect.width * dpr));
      const h = Math.max(1, Math.round(rect.height * dpr));
      if (this.canvas.width === w && this.canvas.height === h && this.msaaTexture) {
        return;
      }
      this.canvas.width = w;
      this.canvas.height = h;

      if (this.backend === "webgpu" && this.device && this.context) {
        this.context.configure({
          device: this.device,
          format: this.format,
          alphaMode: "opaque",
        });
        if (this.msaaTexture) this.msaaTexture.destroy();
        if (this.depthTexture) this.depthTexture.destroy();
        this.msaaTexture = this.device.createTexture({
          size: [w, h],
          sampleCount: 4,
          format: this.format,
          usage: GPUTextureUsage.RENDER_ATTACHMENT,
        });
        this.depthTexture = this.device.createTexture({
          size: [w, h],
          sampleCount: 4,
          format: "depth24plus",
          usage: GPUTextureUsage.RENDER_ATTACHMENT,
        });
      }
      this.renderOnce();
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
          { threshold: 0.05 }
        );
        this._io.observe(this.canvas);
      }

      document.addEventListener("visibilitychange", () => {
        this.docVisible = !document.hidden;
        if (this.docVisible && this.inView) this._startLoop();
      });
    }

    _bindCanvasInput() {
      const c = this.canvas;
      c.addEventListener("pointerdown", (e) => {
        if (e.button !== 0) return;
        this.dragging = true;
        this.lastPointer = [e.clientX, e.clientY];
        c.setPointerCapture(e.pointerId);
      });

      c.addEventListener("pointermove", (e) => {
        if (!this.dragging) return;
        const dx = e.clientX - this.lastPointer[0];
        const dy = e.clientY - this.lastPointer[1];
        this.lastPointer = [e.clientX, e.clientY];
        this.targetYaw -= dx * 0.009;
        this.targetPitch = clamp(this.targetPitch + dy * 0.007, 0.06, 1.38);
        this._ensureFrame();
      });

      const endDrag = () => {
        this.dragging = false;
      };
      c.addEventListener("pointerup", endDrag);
      c.addEventListener("pointercancel", endDrag);

      c.addEventListener("keydown", (e) => {
        if (e.key === "ArrowLeft") {
          e.preventDefault();
          this.targetYaw -= 0.18;
        } else if (e.key === "ArrowRight") {
          e.preventDefault();
          this.targetYaw += 0.18;
        } else if (e.key === "ArrowUp") {
          e.preventDefault();
          this.targetPitch = clamp(this.targetPitch + 0.12, 0.06, 1.38);
        } else if (e.key === "ArrowDown") {
          e.preventDefault();
          this.targetPitch = clamp(this.targetPitch - 0.12, 0.06, 1.38);
        } else if (e.key === "+" || e.key === "=") {
          e.preventDefault();
          this.zoomBy(-0.5);
        } else if (e.key === "-" || e.key === "_") {
          e.preventDefault();
          this.zoomBy(0.5);
        } else if (e.key === "r" || e.key === "R") {
          e.preventDefault();
          this.resetCamera();
        } else if (e.key === " ") {
          e.preventDefault();
          this.setAutoSpin(!this.autoSpin);
        }
        this._ensureFrame();
      });
    }

    setMesh(meshId) {
      if (!MESHES[meshId]) return;
      this.meshId = meshId;
      this.mesh = MESHES[meshId];
      this.groupMask = [1, 1, 1, 1];
      this.target = [...this.mesh.target];
      this.targetYaw = this.mesh.yaw;
      this.targetPitch = this.mesh.pitch;
      this.targetDistance = this.mesh.distance;
      this.sweepTime = reducedMotionQuery.matches ? 1.0 : 0.0;
      this._ensureFrame();
      if (this.onStateChange) this.onStateChange(this);
    }

    setMode(mode) {
      this.mode = mode;
      this._ensureFrame();
      if (this.onStateChange) this.onStateChange(this);
    }

    setTimeOfDay(tod) {
      if (TIME_PRESETS[tod]) {
        this.timeOfDay = tod;
        this._ensureFrame();
      }
    }

    setShowWater(flag) {
      this.showWater = Boolean(flag);
      this._ensureFrame();
    }

    setGroupVisible(groupIndex, visible) {
      this.groupMask[groupIndex] = visible ? 1 : 0;
      this._ensureFrame();
    }

    setAutoSpin(flag) {
      this.autoSpin = Boolean(flag);
      if (this.autoSpin) this._startLoop();
      if (this.onStateChange) this.onStateChange(this);
    }

    zoomBy(delta) {
      this.targetDistance = clamp(this.targetDistance + delta, 2.2, 9.5);
      this._ensureFrame();
    }

    resetCamera() {
      this.targetYaw = this.mesh.yaw;
      this.targetPitch = this.mesh.pitch;
      this.targetDistance = this.mesh.distance;
      this._ensureFrame();
    }

    _ensureFrame() {
      if (!this.rafId) {
        this._startLoop();
      }
    }

    _startLoop() {
      if (this.rafId) return;
      this.lastTs = performance.now();
      const tick = (ts) => {
        this.rafId = 0;
        if (!this.inView || !this.docVisible) return;

        const dt = Math.min(0.05, (ts - this.lastTs) / 1000);
        this.lastTs = ts;

        if (this.autoSpin && !this.dragging) {
          this.targetYaw += dt * 0.34;
        }

        const damp = 1 - Math.exp(-dt * 11);
        this.yaw += (this.targetYaw - this.yaw) * damp;
        this.pitch += (this.targetPitch - this.pitch) * damp;
        this.distance += (this.targetDistance - this.distance) * damp;

        if (this.sweepTime < 1.0) {
          this.sweepTime = Math.min(1.0, this.sweepTime + dt * 1.35);
        }

        this.renderOnce();

        const stillSettling =
          Math.abs(this.targetYaw - this.yaw) > 0.0005 ||
          Math.abs(this.targetPitch - this.pitch) > 0.0005 ||
          Math.abs(this.targetDistance - this.distance) > 0.001 ||
          this.sweepTime < 1.0;

        if (this.autoSpin || this.dragging || stillSettling) {
          this.rafId = requestAnimationFrame(tick);
        }
      };
      this.rafId = requestAnimationFrame(tick);
    }

    _updateCamera() {
      const w = this.canvas.width || 1;
      const h = this.canvas.height || 1;
      const cp = Math.cos(this.pitch);
      this.eyePos[0] = this.target[0] + Math.sin(this.yaw) * cp * this.distance;
      this.eyePos[1] = this.target[1] + Math.sin(this.pitch) * this.distance;
      this.eyePos[2] = this.target[2] + Math.cos(this.yaw) * cp * this.distance;

      perspectiveZO(this.projMat, (42 * Math.PI) / 180, w / h, 0.1, 60.0);
      lookAt(this.viewMat, this.eyePos, this.target, [0, 1, 0]);
      mulMat4(this.vpMat, this.projMat, this.viewMat);
    }

    renderOnce() {
      if (this.backend === "init") return;
      this._updateCamera();
      const preset = TIME_PRESETS[this.timeOfDay] || TIME_PRESETS.day;
      const isLight =
        document.documentElement.getAttribute("data-theme") === "light" ||
        (!document.documentElement.getAttribute("data-theme") &&
          window.matchMedia("(prefers-color-scheme: light)").matches);
      const bg = isLight ? preset.bgLight : preset.bgDark;

      if (this.backend === "webgpu") {
        this._renderWebGPU(preset, bg);
      } else {
        this._render2D(preset, bg);
      }
    }

    _renderWebGPU(preset, bg) {
      if (!this.device || !this.context || !this.msaaTexture) return;
      const gpuMesh = this.gpuMeshes[this.meshId];
      if (!gpuMesh) return;

      const u = this.uniformData;
      u.set(this.vpMat, 0);
      u[16] = this.eyePos[0];
      u[17] = this.eyePos[1];
      u[18] = this.eyePos[2];
      u[19] = 1.0;

      u[20] = preset.lightDir[0];
      u[21] = preset.lightDir[1];
      u[22] = preset.lightDir[2];
      u[23] = 0.0;

      const modeVal = this.mode === "wireframe" ? 1.0 : this.mode === "normals" ? 2.0 : 0.0;
      const sweepEase = 1 - Math.pow(1 - this.sweepTime, 3);
      const sweepY = -0.1 + sweepEase * 2.5;
      const sweepActive = this.sweepTime < 0.99 ? 1.0 - this.sweepTime : 0.0;

      u[24] = modeVal;
      u[25] = sweepY;
      u[26] = sweepActive;
      u[27] = preset.ambient;

      u[28] = this.groupMask[0];
      u[29] = this.groupMask[1];
      u[30] = this.groupMask[2];
      u[31] = this.groupMask[3];

      u[32] = preset.keyColor[0];
      u[33] = preset.keyColor[1];
      u[34] = preset.keyColor[2];
      u[35] = 1.0;

      u[36] = preset.rimColor[0];
      u[37] = preset.rimColor[1];
      u[38] = preset.rimColor[2];
      u[39] = 1.0;

      u[40] = bg[0];
      u[41] = bg[1];
      u[42] = bg[2];
      u[43] = 1.0;

      this.device.queue.writeBuffer(this.uniformBuffer, 0, u);

      try {
        const currentTex = this.context.getCurrentTexture();
        const encoder = this.device.createCommandEncoder();
        const pass = encoder.beginRenderPass({
          colorAttachments: [
            {
              view: this.msaaTexture.createView(),
              resolveTarget: currentTex.createView(),
              clearValue: { r: bg[0], g: bg[1], b: bg[2], a: 1.0 },
              loadOp: "clear",
              storeOp: "discard",
            },
          ],
          depthStencilAttachment: {
            view: this.depthTexture.createView(),
            depthClearValue: 1.0,
            depthLoadOp: "clear",
            depthStoreOp: "discard",
          },
        });

        pass.setBindGroup(0, this.bindGroup);

        // 1. Ground grid
        pass.setPipeline(this.gridPipeline);
        pass.setVertexBuffer(0, this.gridBuf);
        pass.draw(GRID_LINES.length / 4);

        // 2. Solid / occluded mesh triangles
        pass.setPipeline(this.meshPipeline);
        pass.setVertexBuffer(0, gpuMesh.vbuf);
        pass.setIndexBuffer(gpuMesh.ibuf, "uint32");
        pass.drawIndexed(gpuMesh.icount);

        // 3. Structural wireframe edges
        pass.setPipeline(this.edgePipeline);
        pass.setVertexBuffer(0, gpuMesh.ebuf);
        pass.draw(gpuMesh.ecount);

        // 4. Optional water plane (World LOD mode)
        if (this.showWater && this.meshId === "block_grid_01" && this.waterPipeline) {
          pass.setPipeline(this.waterPipeline);
          pass.setVertexBuffer(0, this.waterBuf);
          pass.draw(6);
        }

        pass.end();
        this.device.queue.submit([encoder.finish()]);
      } catch (_err) {
        this._fallbackTo2D();
      }
    }

    _project(x, y, z, w, h) {
      const m = this.vpMat;
      const cx = m[0] * x + m[4] * y + m[8] * z + m[12];
      const cy = m[1] * x + m[5] * y + m[9] * z + m[13];
      const cz = m[2] * x + m[6] * y + m[10] * z + m[14];
      const cw = m[3] * x + m[7] * y + m[11] * z + m[15];
      if (cw <= 0.05) return null;
      return [(cx / cw * 0.5 + 0.5) * w, (0.5 - cy / cw * 0.5) * h, cz / cw];
    }

    _render2D(preset, bg) {
      const ctx = this.ctx2d;
      if (!ctx) return;
      const w = this.canvas.width;
      const h = this.canvas.height;

      const bgR = Math.round(bg[0] * 255);
      const bgG = Math.round(bg[1] * 255);
      const bgB = Math.round(bg[2] * 255);
      ctx.fillStyle = `rgb(${bgR}, ${bgG}, ${bgB})`;
      ctx.fillRect(0, 0, w, h);

      // 1. Ground grid
      ctx.lineWidth = Math.max(1, w / 900);
      for (let i = 0; i < GRID_LINES.length; i += 8) {
        const a = this._project(GRID_LINES[i], GRID_LINES[i + 1], GRID_LINES[i + 2], w, h);
        const b = this._project(GRID_LINES[i + 4], GRID_LINES[i + 5], GRID_LINES[i + 6], w, h);
        if (!a || !b) continue;
        const kind = GRID_LINES[i + 3];
        if (kind === 2) ctx.strokeStyle = "rgba(224, 176, 80, 0.42)";
        else if (kind === 3) ctx.strokeStyle = "rgba(59, 130, 246, 0.45)";
        else ctx.strokeStyle = "rgba(110, 114, 126, 0.24)";
        ctx.beginPath();
        ctx.moveTo(a[0], a[1]);
        ctx.lineTo(b[0], b[1]);
        ctx.stroke();
      }

      // Optional flat water plane for World LOD demo
      if (this.showWater && this.meshId === "block_grid_01") {
        const corners = [
          this._project(-3.8, 0.08, -3.8, w, h),
          this._project(3.8, 0.08, -3.8, w, h),
          this._project(3.8, 0.08, 3.8, w, h),
          this._project(-3.8, 0.08, 3.8, w, h),
        ];
        if (corners.every(Boolean)) {
          ctx.fillStyle = "rgba(37, 99, 235, 0.22)";
          ctx.strokeStyle = "rgba(96, 165, 250, 0.45)";
          ctx.beginPath();
          ctx.moveTo(corners[0][0], corners[0][1]);
          for (let i = 1; i < 4; i++) ctx.lineTo(corners[i][0], corners[i][1]);
          ctx.closePath();
          ctx.fill();
          ctx.stroke();
        }
      }

      // 2. Depth-sorted triangles
      const mesh = this.mesh;
      const verts = mesh.verts;
      const indices = mesh.indices;
      const lx = preset.lightDir[0], ly = preset.lightDir[1], lz = preset.lightDir[2];
      const llen = Math.hypot(lx, ly, lz) || 1;
      const nlx = lx / llen, nly = ly / llen, nlz = lz / llen;
      const sweepEase = 1 - Math.pow(1 - this.sweepTime, 3);
      const sweepY = -0.1 + sweepEase * 2.5;
      const sweepActive = this.sweepTime < 0.99 ? 1.0 - this.sweepTime : 0.0;

      const tris = [];
      for (let i = 0; i < indices.length; i += 3) {
        const i0 = indices[i] * 8;
        const i1 = indices[i + 1] * 8;
        const i2 = indices[i + 2] * 8;
        const grp = Math.round(verts[i0 + 7]);
        if (!this.groupMask[grp]) continue;

        const p0 = this._project(verts[i0], verts[i0 + 1], verts[i0 + 2], w, h);
        const p1 = this._project(verts[i1], verts[i1 + 1], verts[i1 + 2], w, h);
        const p2 = this._project(verts[i2], verts[i2 + 1], verts[i2 + 2], w, h);
        if (!p0 || !p1 || !p2) continue;

        const avgZ = (p0[2] + p1[2] + p2[2]) / 3;
        const nx = verts[i0 + 3], ny = verts[i0 + 4], nz = verts[i0 + 5];
        const tint = verts[i0 + 6];
        const wy = (verts[i0 + 1] + verts[i1 + 1] + verts[i2 + 1]) / 3;
        tris.push({ p0, p1, p2, avgZ, nx, ny, nz, tint, wy });
      }

      tris.sort((a, b) => b.avgZ - a.avgZ);

      for (const t of tris) {
        ctx.beginPath();
        ctx.moveTo(t.p0[0], t.p0[1]);
        ctx.lineTo(t.p1[0], t.p1[1]);
        ctx.lineTo(t.p2[0], t.p2[1]);
        ctx.closePath();

        if (this.mode === "wireframe") {
          ctx.fillStyle = `rgb(${Math.round(bgR * 1.12)}, ${Math.round(bgG * 1.12)}, ${Math.round(bgB * 1.12)})`;
          ctx.fill();
          continue;
        }

        if (this.mode === "normals") {
          const r = Math.round((t.nx * 0.5 + 0.5) * 240);
          const g = Math.round((t.ny * 0.5 + 0.5) * 240);
          const b = Math.round((t.nz * 0.5 + 0.5) * 240);
          ctx.fillStyle = `rgb(${r},${g},${b})`;
          ctx.fill();
          continue;
        }

        const ndotl = Math.max(0, t.nx * nlx + t.ny * nly + t.nz * nlz);
        const hemi = t.ny * 0.5 + 0.5;
        const shade = preset.ambient + ndotl * 0.72 + hemi * 0.14;
        const baseR = 46 + t.tint * 102;
        const baseG = 48 + t.tint * 92;
        const baseB = 56 + t.tint * 72;

        let r = baseR * shade * preset.keyColor[0];
        let g = baseG * shade * preset.keyColor[1];
        let b = baseB * shade * preset.keyColor[2];

        if (sweepActive > 0.01) {
          const band = Math.max(0, 1 - Math.abs(t.wy - sweepY) / 0.16) * sweepActive;
          r += 224 * band * 0.45;
          g += 176 * band * 0.45;
          b += 80 * band * 0.45;
        }

        ctx.fillStyle = `rgb(${clamp(Math.round(r), 0, 255)},${clamp(Math.round(g), 0, 255)},${clamp(Math.round(b), 0, 255)})`;
        ctx.fill();
      }

      // 3. Clean structural wireframe edges
      const edges = mesh.edges;
      ctx.lineWidth = Math.max(1, w / 860);
      ctx.strokeStyle =
        this.mode === "wireframe"
          ? "rgba(224, 176, 80, 0.85)"
          : this.mode === "normals"
          ? "rgba(235, 240, 250, 0.25)"
          : "rgba(224, 176, 80, 0.24)";
      ctx.beginPath();
      for (let i = 0; i < edges.length; i += 8) {
        const grp = Math.round(edges[i + 3]);
        if (!this.groupMask[grp]) continue;
        const a = this._project(edges[i], edges[i + 1], edges[i + 2], w, h);
        const b = this._project(edges[i + 4], edges[i + 5], edges[i + 6], w, h);
        if (!a || !b) continue;
        ctx.moveTo(a[0], a[1]);
        ctx.lineTo(b[0], b[1]);
      }
      ctx.stroke();
    }
  }

  global.CrabViewport = CrabViewport;
  global.CRAB_MESHES = MESHES;
})(window);
