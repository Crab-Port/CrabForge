/* CrabForge interactive 3D viewport (WebGPU -> WebGL2 -> occluded Canvas 2D).
 * Uses only procedural neutral CAD geometry (zero game assets).
 */

(function (global) {
  "use strict";

  const reducedMotionQuery = window.matchMedia("(prefers-reduced-motion: reduce)");
  const lightThemeQuery = window.matchMedia("(prefers-color-scheme: light)");

  // ---- Minimal allocation-free 3D math (column-major) ----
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

  function perspectiveNO(out, fovy, aspect, near, far) {
    const f = 1.0 / Math.tan(fovy * 0.5);
    const nf = 1.0 / (near - far);
    out.fill(0);
    out[0] = f / aspect;
    out[5] = f;
    out[10] = (far + near) * nf;
    out[11] = -1.0;
    out[14] = 2 * far * near * nf;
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

  function cross3(a, b) {
    return [
      a[1] * b[2] - a[2] * b[1],
      a[2] * b[0] - a[0] * b[2],
      a[0] * b[1] - a[1] * b[0],
    ];
  }

  function norm3(v) {
    const l = Math.hypot(v[0], v[1], v[2]) || 1;
    return [v[0] / l, v[1] / l, v[2] / l];
  }

  // ---- CAD-Precision Procedural 3D Mesh Builder ----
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

    _emitHexahedron(pts, tint, group) {
      // pts[0..3]: -Z face (BL, BR, TR, TL), pts[4..7]: +Z face (BL, BR, TR, TL)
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

    // Axis-aligned box grounded/positioned by exact min/max bounds
    addBounds(x0, y0, z0, x1, y1, z1, group, tint) {
      const pts = [
        [x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0],
        [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1],
      ];
      this._emitHexahedron(pts, tint, group);
    }

    // Axis-aligned box by center and size
    addBox(cx, cy, cz, sx, sy, sz, group, tint) {
      const hx = sx * 0.5, hy = sy * 0.5, hz = sz * 0.5;
      this.addBounds(cx - hx, cy - hy, cz - hz, cx + hx, cy + hy, cz + hz, group, tint);
    }

    // Box defined in a tilted X-axis plane anchored at exact 3D origin (ox, oy, oz)
    // angleX < 0 tilts local +Y backward toward -Z and raises local +Z upward toward +Y.
    addPlaneBox(ox, oy, oz, angleX, lx, ly, lz, sx, sy, sz, group, tint) {
      const c = Math.cos(angleX);
      const s = Math.sin(angleX);
      const hx = sx * 0.5, hy = sy * 0.5, hz = sz * 0.5;
      const corners = [
        [lx - hx, ly - hy, lz - hz],
        [lx + hx, ly - hy, lz - hz],
        [lx + hx, ly + hy, lz - hz],
        [lx - hx, ly + hy, lz - hz],
        [lx - hx, ly - hy, lz + hz],
        [lx + hx, ly - hy, lz + hz],
        [lx + hx, ly + hy, lz + hz],
        [lx - hx, ly + hy, lz + hz],
      ];
      const pts = corners.map(([x, y, z]) => [
        ox + x,
        oy + y * c - z * s,
        oz + y * s + z * c,
      ]);
      this._emitHexahedron(pts, tint, group);
    }

    // Exact point-to-point structural beam connecting p0 to p1 with rectangular cross section
    addBeam(p0, p1, wA, wB, group, tint) {
      const axis = norm3([p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]]);
      const ref = Math.abs(axis[1]) < 0.92 ? [0, 1, 0] : [1, 0, 0];
      const u = norm3(cross3(ref, axis));
      const v = norm3(cross3(axis, u));
      const hu = wA * 0.5;
      const hv = wB * 0.5;

      const ring = (p) => [
        [p[0] - u[0] * hu - v[0] * hv, p[1] - u[1] * hu - v[1] * hv, p[2] - u[2] * hu - v[2] * hv],
        [p[0] + u[0] * hu - v[0] * hv, p[1] + u[1] * hu - v[1] * hv, p[2] + u[2] * hu - v[2] * hv],
        [p[0] + u[0] * hu + v[0] * hv, p[1] + u[1] * hu + v[1] * hv, p[2] + u[2] * hu + v[2] * hv],
        [p[0] - u[0] * hu + v[0] * hv, p[1] - u[1] * hu + v[1] * hv, p[2] - u[2] * hu + v[2] * hv],
      ];
      const r0 = ring(p0);
      const r1 = ring(p1);
      this._emitHexahedron([...r0, ...r1], tint, group);
    }

    // Coaxial regular prism from exact y0 to y1
    addPrism(cx, y0, cz, rBottom, rTop, height, sides, group, tint) {
      const y1 = y0 + height;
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

      if (rTop > 0.001) {
        const centerTop = this._pushVert(cx, y1, cz, 0, 1, 0, tint, group);
        for (let i = 0; i < sides; i++) {
          const j = (i + 1) % sides;
          const a = this._pushVert(top[i][0], top[i][1], top[i][2], 0, 1, 0, tint, group);
          const b = this._pushVert(top[j][0], top[j][1], top[j][2], 0, 1, 0, tint, group);
          this.indices.push(centerTop, b, a);
        }
      }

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
      const groupTris = [0, 0, 0, 0];
      for (let i = 0; i < this.indices.length; i += 3) {
        const grp = Math.round(this.verts[this.indices[i] * 8 + 7] || 0);
        if (grp >= 0 && grp < groupTris.length) groupTris[grp]++;
      }
      return {
        ...meta,
        verts: new Float32Array(this.verts),
        indices: new Uint32Array(this.indices),
        edges: new Float32Array(this.edges),
        groupTris,
        totalTris: Math.floor(this.indices.length / 3),
        totalVerts: Math.floor(this.verts.length / 8),
      };
    }
  }

  // ---- Model 1: Architectural Park Bench (exact coplanar slats & flush joints) ----
  function createBenchMesh() {
    const b = new MeshBuilder();
    const benchWidth = 2.24;
    const frameXs = [-0.92, 0.0, 0.92];
    const zFront = 0.25;
    const zRear = -0.25;

    // Exact shared tilted coordinate frames
    const seatOriginY = 0.47;
    const seatAngle = -0.055; // front slightly higher than rear
    const sinS = Math.sin(seatAngle);
    const cosS = Math.cos(seatAngle);

    // Exact Y of seat bearer centerline at front & rear leg Z positions
    const yAtFront = seatOriginY - zFront * sinS; // ~0.484
    const yAtRear = seatOriginY - zRear * sinS;   // ~0.456
    const bearerH = 0.048;

    // Backrest pivot joins flush at rear of seat bearer
    const backOriginY = yAtRear;
    const backOriginZ = zRear - 0.015;
    const backAngle = -0.21; // ~12 deg comfortable backward recline

    // Group 0: Slats (warm timber)
    // 5 seat slats resting flush on top of seat bearers (localY = bearerH/2 + slatH/2)
    const seatSlatH = 0.034;
    const seatSlatLocalY = bearerH * 0.5 + seatSlatH * 0.5;
    for (let i = 0; i < 5; i++) {
      const lz = -0.22 + i * 0.11;
      b.addPlaneBox(0, seatOriginY, 0, seatAngle, 0, seatSlatLocalY, lz, benchWidth, seatSlatH, 0.088, 0, 0.9);
    }

    // 4 backrest slats resting flush on front face of reclined backrest spines
    const spineDepth = 0.048;
    const backSlatThick = 0.034;
    const backSlatLocalZ = spineDepth * 0.5 + backSlatThick * 0.5;
    for (let i = 0; i < 4; i++) {
      const ly = 0.14 + i * 0.125;
      b.addPlaneBox(0, backOriginY, backOriginZ, backAngle, 0, ly, backSlatLocalZ, benchWidth, 0.095, backSlatThick, 0, 0.9);
    }

    // Group 1: Steel Frame (vertical legs, flush bearers, flush spines, exact armrests)
    const armTopY = 0.68;
    const armRailH = 0.036;
    const armRailMidY = armTopY - armRailH * 0.5;
    // Exact Z coordinate where backrest spine meets the armrest height
    const dyArm = armRailMidY - backOriginY;
    const zSpineAtArm = backOriginZ + dyArm * Math.tan(backAngle);

    for (let idx = 0; idx < frameXs.length; idx++) {
      const x = frameXs[idx];
      const isEnd = idx !== 1;

      // Grounded foot plates (y: 0.00..0.035)
      b.addBounds(x - 0.055, 0.0, zFront - 0.055, x + 0.055, 0.035, zFront + 0.055, 1, 0.36);
      b.addBounds(x - 0.055, 0.0, zRear - 0.055, x + 0.055, 0.035, zRear + 0.055, 1, 0.36);

      // Strictly vertical front & rear legs terminating cleanly inside seat bearer
      b.addBounds(x - 0.026, 0.035, zFront - 0.026, x + 0.026, yAtFront, zFront + 0.026, 1, 0.28);
      b.addBounds(x - 0.026, 0.035, zRear - 0.026, x + 0.026, yAtRear, zRear + 0.026, 1, 0.28);

      // Lower horizontal cross brace connecting front & rear legs flush
      b.addBounds(x - 0.020, 0.14, zRear + 0.024, x + 0.020, 0.18, zFront - 0.024, 1, 0.26);

      // Coplanar tilted seat bearer bar directly under all 5 seat slats
      b.addPlaneBox(x, seatOriginY, 0, seatAngle, 0, 0, 0, 0.052, bearerH, 0.58, 1, 0.30);

      // Coplanar reclined backrest spine extending directly up from rear joint
      b.addPlaneBox(x, backOriginY, backOriginZ, backAngle, 0, 0.29, 0, 0.052, 0.60, spineDepth, 1, 0.30);

      if (isEnd) {
        // Front armrest upright post rising cleanly from front seat bearer to armrest underside
        b.addBounds(x - 0.024, yAtFront, zFront - 0.024, x + 0.024, armTopY - armRailH, zFront + 0.024, 1, 0.30);
        // Horizontal armrest rail spanning cleanly from front post right into reclined backrest spine
        b.addBounds(x - 0.034, armTopY - armRailH, zSpineAtArm - 0.01, x + 0.034, armTopY, zFront + 0.038, 1, 0.44);
      }
    }

    // Central longitudinal tie bar connecting all 3 lower cross braces flush
    b.addBounds(-0.92, 0.14, -0.022, 0.92, 0.18, 0.022, 1, 0.26);

    return b.build({
      id: "prop_bench_01",
      target: [0, 0.52, -0.04],
      distance: 4.0,
      yaw: 0.72,
      pitch: 0.32,
      groups: [
        { id: 0, label: "Slats" },
        { id: 1, label: "Frame" },
      ],
    });
  }

  // ---- Model 2: Architectural Street Lantern (100% coaxial & exact corner struts) ----
  function createLanternMesh() {
    const b = new MeshBuilder();
    // Group 0: Base & Column
    b.addPrism(0, 0.00, 0, 0.38, 0.36, 0.11, 8, 0, 0.30);
    b.addPrism(0, 0.11, 0, 0.30, 0.20, 0.24, 8, 0, 0.36);
    b.addPrism(0, 0.35, 0, 0.125, 0.095, 1.22, 8, 0, 0.30);
    b.addPrism(0, 0.96, 0, 0.135, 0.135, 0.07, 8, 0, 0.48);
    b.addPrism(0, 1.57, 0, 0.095, 0.20, 0.11, 8, 0, 0.42);

    // Group 1: Lantern Housing (exact corner geometry for 4-sided lantern)
    b.addPrism(0, 1.68, 0, 0.24, 0.23, 0.06, 4, 1, 0.34); // base tray
    b.addPrism(0, 1.74, 0, 0.145, 0.205, 0.44, 4, 1, 0.92); // recessed glass lantern core

    // 4 exact sloped corner struts connecting tray corners flush to roof cornice corners
    const rBot = 0.215 * Math.SQRT1_2;
    const rTop = 0.285 * Math.SQRT1_2;
    for (const sx of [-1, 1]) {
      for (const sz of [-1, 1]) {
        b.addBeam(
          [sx * rBot, 1.73, sz * rBot],
          [sx * rTop, 2.19, sz * rTop],
          0.032,
          0.032,
          1,
          0.28
        );
      }
    }

    b.addPrism(0, 2.18, 0, 0.34, 0.34, 0.05, 4, 1, 0.34); // cornice eaves
    b.addPrism(0, 2.23, 0, 0.32, 0.055, 0.22, 4, 1, 0.36); // pyramidal roof
    b.addPrism(0, 2.45, 0, 0.05, 0.012, 0.16, 4, 1, 0.78); // finial

    return b.build({
      id: "prop_lantern_02",
      target: [0, 1.24, 0],
      distance: 4.5,
      yaw: 0.56,
      pitch: 0.24,
      groups: [
        { id: 0, label: "Column" },
        { id: 1, label: "Housing" },
      ],
    });
  }

  // ---- Model 3: World LOD Sector Massing (clean orthogonal urban grid, all grounded on y=0) ----
  function createWorldBlockMesh() {
    const b = new MeshBuilder();

    // Group 0: HD Central Courtyard Sector
    b.addBounds(-1.14, 0.0, -1.14, 1.14, 0.12, 1.14, 0, 0.34); // central plinth

    // NW Stepped Tower (flush on plinth y=0.12)
    b.addBounds(-0.96, 0.12, -0.94, -0.10, 0.98, -0.06, 0, 0.84);
    b.addBounds(-0.99, 0.98, -0.97, -0.07, 1.05, -0.03, 0, 0.46);
    b.addBounds(-0.74, 1.05, -0.72, -0.32, 1.24, -0.28, 0, 0.64);

    // NE Colonnade Pavilion (exact 4 corner pillars under aligned roof slab)
    const cx = 0.54, cz = -0.50;
    for (const px of [-0.30, 0.30]) {
      for (const pz of [-0.30, 0.30]) {
        b.addBounds(cx + px - 0.045, 0.12, cz + pz - 0.045, cx + px + 0.045, 0.54, cz + pz + 0.045, 0, 0.52);
      }
    }
    b.addBounds(cx - 0.38, 0.54, cz - 0.38, cx + 0.38, 0.62, cz + 0.38, 0, 0.72);

    // Aligned skybridge connecting NW Tower directly into NE Pavilion
    b.addBounds(-0.10, 0.46, -0.62, 0.16, 0.56, -0.38, 0, 0.92);

    // SE Hall Block
    b.addBounds(0.12, 0.12, 0.10, 0.96, 0.64, 0.94, 0, 0.76);
    b.addBounds(0.09, 0.64, 0.07, 0.99, 0.70, 0.97, 0, 0.46);

    // SW Low Step Terrace
    b.addBounds(-0.94, 0.12, 0.16, -0.16, 0.32, 0.94, 0, 0.58);

    // Group 1: LOD Mid Ring (clean avenue spacing, every block grounded at y=0)
    const lodBlocks = [
      [-2.24, -0.96, -1.44, 0.12, 0.72],
      [-2.24, 0.36, -1.44, 1.12, 0.46],
      [1.44, -0.96, 2.24, 0.08, 0.86],
      [1.44, 0.32, 2.24, 1.12, 0.54],
      [-0.84, -2.22, 0.84, -1.44, 0.58],
      [-0.78, 1.44, 0.78, 2.18, 0.42],
    ];
    for (const [x0, z0, x1, z1, h] of lodBlocks) {
      b.addBounds(x0, 0.0, z0, x1, h, z1, 1, 0.54);
    }

    // Group 2: SLOD Outer Perimeter Silhouettes (grounded at y=0)
    const slodBlocks = [
      [-3.32, -2.24, -2.52, -1.44, 0.34],
      [2.52, -2.24, 3.32, -1.44, 0.44],
      [-3.32, 1.44, -2.52, 2.22, 0.30],
      [2.52, 1.44, 3.32, 2.22, 0.38],
      [-0.86, -3.26, 0.86, -2.52, 0.32],
    ];
    for (const [x0, z0, x1, z1, h] of slodBlocks) {
      b.addBounds(x0, 0.0, z0, x1, h, z1, 2, 0.30);
    }

    return b.build({
      id: "block_grid_01",
      target: [0, 0.36, 0],
      distance: 6.4,
      yaw: 0.76,
      pitch: 0.48,
      groups: [
        { id: 0, label: "HD" },
        { id: 1, label: "LOD" },
        { id: 2, label: "SLOD" },
      ],
    });
  }

  // ---- Model 4: Articulated Study Mannequin (exact kinematic joint chains) ----
  function createMannequinMesh() {
    const b = new MeshBuilder();

    // Group 3: Stepped circular turntable plinth (y: 0.00..0.12)
    b.addPrism(0, 0.00, 0, 0.56, 0.54, 0.075, 16, 3, 0.30);
    b.addPrism(0, 0.075, 0, 0.44, 0.42, 0.045, 16, 3, 0.44);

    // Group 2: Legs & Arms (exact joint-to-joint beams, 100% symmetric & connected)
    for (const side of [-1, 1]) {
      const ankle = [side * 0.125, 0.19, 0.00];
      const knee = [side * 0.125, 0.58, 0.01];
      const hip = [side * 0.115, 0.98, 0.00];

      // Grounded foot centered under ankle (y: 0.12..0.19)
      b.addBounds(side * 0.125 - 0.048, 0.12, -0.06, side * 0.125 + 0.048, 0.19, 0.14, 2, 0.38);
      // Lower leg (ankle -> knee), knee cap, upper leg (knee -> hip)
      b.addBeam(ankle, knee, 0.084, 0.084, 2, 0.62);
      b.addBox(knee[0], knee[1], knee[2], 0.092, 0.085, 0.092, 2, 0.88);
      b.addBeam(knee, hip, 0.104, 0.104, 2, 0.62);

      // Arm chain: shoulder -> elbow -> wrist
      const shoulder = [side * 0.255, 1.56, 0.00];
      const elbow = [side * 0.295, 1.26, -0.01];
      const wrist = [side * 0.305, 0.98, 0.04];

      b.addBox(shoulder[0], shoulder[1], shoulder[2], 0.095, 0.095, 0.095, 2, 0.88);
      b.addBeam(shoulder, elbow, 0.080, 0.080, 2, 0.62);
      b.addBox(elbow[0], elbow[1], elbow[2], 0.084, 0.084, 0.084, 2, 0.88);
      b.addBeam(elbow, wrist, 0.072, 0.072, 2, 0.62);
      b.addBox(wrist[0], wrist[1] - 0.055, wrist[2] + 0.01, 0.062, 0.095, 0.075, 2, 0.45);
    }

    // Group 1: Torso (pelvis -> waist -> chest -> shoulder yoke)
    b.addBounds(-0.17, 0.94, -0.095, 0.17, 1.11, 0.095, 1, 0.56);
    b.addPrism(0, 1.11, 0, 0.125, 0.14, 0.13, 12, 1, 0.44);
    b.addBounds(-0.19, 1.24, -0.105, 0.19, 1.56, 0.105, 1, 0.84);
    b.addBounds(-0.24, 1.53, -0.085, 0.24, 1.61, 0.085, 1, 0.72);

    // Group 0: Neck & Sculpted Faceted Head
    b.addPrism(0, 1.61, 0, 0.058, 0.054, 0.10, 12, 0, 0.50);
    b.addPrism(0, 1.71, 0.005, 0.072, 0.106, 0.085, 12, 0, 0.88);
    b.addPrism(0, 1.795, 0.005, 0.106, 0.096, 0.155, 12, 0, 0.92);
    b.addPrism(0, 1.95, 0.005, 0.096, 0.042, 0.055, 12, 0, 0.86);

    return b.build({
      id: "rig_mannequin_01",
      target: [0, 1.04, 0],
      distance: 4.1,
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
      const isAxis = i === 0;
      out.push(-extent * step, 0, p, isAxis ? 2 : 1, extent * step, 0, p, isAxis ? 2 : 1);
      out.push(p, 0, -extent * step, isAxis ? 3 : 1, p, 0, extent * step, isAxis ? 3 : 1);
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
  const WATER_QUAD = new Float32Array([
    -4.2, 0.07, -4.2, 1,
     4.2, 0.07, -4.2, 1,
     4.2, 0.07,  4.2, 1,
    -4.2, 0.07, -4.2, 1,
     4.2, 0.07,  4.2, 1,
    -4.2, 0.07,  4.2, 1,
  ]);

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

  // ---- WGSL Shaders (Tier 1: WebGPU) ----
  const WGSL_SHADER = /* wgsl */ `
    struct Uniforms {
      viewProj: mat4x4<f32>,
      eyePos: vec4<f32>,
      lightDir: vec4<f32>,
      params: vec4<f32>,
      groupMask: vec4<f32>,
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
      if (in.vis < 0.5) { discard; }
      let mode = u.params.x;
      let n = normalize(in.normal);

      if (mode > 0.5 && mode < 1.5) {
        return vec4<f32>(u.bgColor.rgb * 1.12, 1.0);
      }
      if (mode >= 1.5) {
        return vec4<f32>(n * 0.5 + vec3<f32>(0.5), 1.0);
      }

      let l = normalize(u.lightDir.xyz);
      let v = normalize(u.eyePos.xyz - in.worldPos);
      let ndotl = max(dot(n, l), 0.0);
      let backFill = max(dot(n, normalize(vec3<f32>(-l.x, 0.42, -l.z))), 0.0) * 0.34;
      let hemi = n.y * 0.5 + 0.5;
      let rim = pow(1.0 - max(dot(n, v), 0.0), 2.4);

      let darkMat = vec3<f32>(0.24, 0.26, 0.30);
      let lightMat = vec3<f32>(0.70, 0.65, 0.56);
      let albedo = mix(darkMat, lightMat, in.tint);

      let ambientTerm = mix(vec3<f32>(0.15, 0.16, 0.20), vec3<f32>(0.32, 0.34, 0.38), hemi) * (u.params.w * 2.3);
      var col = albedo * (ambientTerm + u.keyColor.rgb * ndotl * 0.92 + vec3<f32>(0.50, 0.66, 0.92) * backFill);
      col += u.rimColor.rgb * rim * 0.28;

      if (u.params.z > 0.01) {
        let band = smoothstep(0.14, 0.0, abs(in.worldPos.y - u.params.y)) * u.params.z;
        col += vec3<f32>(0.88, 0.69, 0.31) * band * 0.55;
      }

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
      clip.z -= 0.0005 * clip.w;
      out.clipPos = clip;
      out.worldPos = in.pos;
      out.kind = in.kind;
      out.vis = 1.0;
      return out;
    }

    @fragment
    fn fsEdge(in: LineOut) -> @location(0) vec4<f32> {
      if (in.vis < 0.5) { discard; }
      let mode = u.params.x;
      var col = vec3<f32>(0.88, 0.69, 0.31);
      var alpha = 0.85;
      if (mode < 0.5) {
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
      if (fade <= 0.01) { discard; }
      var col = vec3<f32>(0.26, 0.27, 0.30);
      var alpha = 0.55 * fade;
      if (in.kind > 1.5 && in.kind < 2.5) {
        col = vec3<f32>(0.88, 0.69, 0.31);
        alpha = 0.50 * fade;
      } else if (in.kind >= 2.5) {
        col = vec3<f32>(0.23, 0.51, 0.96);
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

  // ---- GLSL ES 3.00 Shaders (Tier 2: WebGL2 hardware depth-buffered renderer) ----
  const GL_MESH_VS = `#version 300 es
    layout(location = 0) in vec3 aPos;
    layout(location = 1) in vec3 aNorm;
    layout(location = 2) in float aTint;
    layout(location = 3) in float aGrp;
    uniform mat4 uVP;
    uniform vec4 uGroupMask;
    out vec3 vWorld;
    out vec3 vNorm;
    out float vTint;
    out float vVis;
    float grpVis(float g) {
      int gi = int(g + 0.5);
      if (gi == 0) return uGroupMask.x;
      if (gi == 1) return uGroupMask.y;
      if (gi == 2) return uGroupMask.z;
      return uGroupMask.w;
    }
    void main() {
      float vis = grpVis(aGrp);
      if (vis < 0.5) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        vVis = 0.0;
        return;
      }
      gl_Position = uVP * vec4(aPos, 1.0);
      vWorld = aPos;
      vNorm = normalize(aNorm);
      vTint = aTint;
      vVis = 1.0;
    }
  `;

  const GL_MESH_FS = `#version 300 es
    precision highp float;
    in vec3 vWorld;
    in vec3 vNorm;
    in float vTint;
    in float vVis;
    uniform vec4 uEye;
    uniform vec4 uLightDir;
    uniform vec4 uParams;
    uniform vec4 uKeyCol;
    uniform vec4 uRimCol;
    uniform vec4 uBgCol;
    out vec4 fragColor;
    void main() {
      if (vVis < 0.5) discard;
      float mode = uParams.x;
      vec3 n = normalize(vNorm);
      if (mode > 0.5 && mode < 1.5) {
        fragColor = vec4(uBgCol.rgb * 1.12, 1.0);
        return;
      }
      if (mode >= 1.5) {
        fragColor = vec4(n * 0.5 + 0.5, 1.0);
        return;
      }
      vec3 l = normalize(uLightDir.xyz);
      vec3 v = normalize(uEye.xyz - vWorld);
      float ndotl = max(dot(n, l), 0.0);
      float backFill = max(dot(n, normalize(vec3(-l.x, 0.42, -l.z))), 0.0) * 0.34;
      float hemi = n.y * 0.5 + 0.5;
      float rim = pow(1.0 - max(dot(n, v), 0.0), 2.4);
      vec3 albedo = mix(vec3(0.24, 0.26, 0.30), vec3(0.70, 0.65, 0.56), vTint);
      vec3 amb = mix(vec3(0.15, 0.16, 0.20), vec3(0.32, 0.34, 0.38), hemi) * (uParams.w * 2.3);
      vec3 col = albedo * (amb + uKeyCol.rgb * ndotl * 0.92 + vec3(0.50, 0.66, 0.92) * backFill);
      col += uRimCol.rgb * rim * 0.28;
      if (uParams.z > 0.01) {
        float band = smoothstep(0.14, 0.0, abs(vWorld.y - uParams.y)) * uParams.z;
        col += vec3(0.88, 0.69, 0.31) * band * 0.55;
      }
      float fog = clamp((length(vWorld - uEye.xyz) - 9.0) / 14.0, 0.0, 0.45);
      fragColor = vec4(mix(col, uBgCol.rgb, fog), 1.0);
    }
  `;

  const GL_LINE_VS = `#version 300 es
    layout(location = 0) in vec3 aPos;
    layout(location = 1) in float aKind;
    uniform mat4 uVP;
    uniform vec4 uGroupMask;
    uniform float uIsEdge;
    out vec3 vWorld;
    out float vKind;
    out float vVis;
    float grpVis(float g) {
      int gi = int(g + 0.5);
      if (gi == 0) return uGroupMask.x;
      if (gi == 1) return uGroupMask.y;
      if (gi == 2) return uGroupMask.z;
      return uGroupMask.w;
    }
    void main() {
      if (uIsEdge > 0.5 && grpVis(aKind) < 0.5) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        vVis = 0.0;
        return;
      }
      vec4 clip = uVP * vec4(aPos, 1.0);
      if (uIsEdge > 0.5) clip.z -= 0.0012 * clip.w;
      gl_Position = clip;
      vWorld = aPos;
      vKind = aKind;
      vVis = 1.0;
    }
  `;

  const GL_LINE_FS = `#version 300 es
    precision highp float;
    in vec3 vWorld;
    in float vKind;
    in float vVis;
    uniform vec4 uParams;
    uniform float uPassType; // 0 = grid, 1 = edge, 2 = water
    out vec4 fragColor;
    void main() {
      if (vVis < 0.5) discard;
      if (uPassType > 1.5) {
        float fade = smoothstep(5.6, 2.0, length(vWorld.xz));
        fragColor = vec4(0.16, 0.42, 0.88, 0.24 * fade);
        return;
      }
      if (uPassType < 0.5) {
        float fade = smoothstep(6.2, 1.4, length(vWorld.xz));
        if (fade <= 0.01) discard;
        vec3 col = vec3(0.26, 0.27, 0.30);
        float a = 0.55 * fade;
        if (vKind > 1.5 && vKind < 2.5) { col = vec3(0.88, 0.69, 0.31); a = 0.50 * fade; }
        else if (vKind >= 2.5) { col = vec3(0.23, 0.51, 0.96); a = 0.50 * fade; }
        fragColor = vec4(col, a);
        return;
      }
      float mode = uParams.x;
      vec3 col = vec3(0.88, 0.69, 0.31);
      float a = 0.85;
      if (mode < 0.5) a = 0.24;
      else if (mode >= 1.5) { col = vec3(0.92, 0.94, 0.98); a = 0.22; }
      if (uParams.z > 0.01) {
        float band = smoothstep(0.22, 0.0, abs(vWorld.y - uParams.y)) * uParams.z;
        a = clamp(a + band * 0.7, 0.0, 1.0);
      }
      fragColor = vec4(col, a);
    }
  `;

  function compileGL(gl, type, src) {
    const sh = gl.createShader(type);
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      gl.deleteShader(sh);
      return null;
    }
    return sh;
  }

  function linkGL(gl, vsSrc, fsSrc) {
    const vs = compileGL(gl, gl.VERTEX_SHADER, vsSrc);
    const fs = compileGL(gl, gl.FRAGMENT_SHADER, fsSrc);
    if (!vs || !fs) return null;
    const p = gl.createProgram();
    gl.attachShader(p, vs);
    gl.attachShader(p, fs);
    gl.linkProgram(p);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) {
      gl.deleteProgram(p);
      return null;
    }
    return p;
  }

  // ---- Main Viewport Controller (WebGPU -> WebGL2 -> occluded Canvas 2D) ----
  class CrabViewport {
    constructor(canvas, options = {}) {
      this.canvas = canvas;
      this.meshId = options.mesh || "prop_bench_01";
      this.mode = options.mode || "shaded";
      this.timeOfDay = options.timeOfDay || "day";
      this.showWater = Boolean(options.showWater);
      this.autoSpin = options.autoSpin !== false && !reducedMotionQuery.matches;
      this.lockCamera = Boolean(options.lockCamera);
      this.onBackend = options.onBackend || null;
      this.onStateChange = options.onStateChange || null;
      this.onStats = options.onStats || null;
      this._statsFrames = 0;
      this._statsAt = 0;
      this._frameMs = 0;

      this.groupMask = [1, 1, 1, 1];
      this.mesh = MESHES[this.meshId] || MESHES.prop_bench_01;

      this.yaw = options.yaw !== undefined ? options.yaw : this.mesh.yaw;
      this.pitch = options.pitch !== undefined ? options.pitch : this.mesh.pitch;
      this.distance = options.distance !== undefined ? options.distance : this.mesh.distance;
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

      this.projMat = new Float32Array(16);
      this.viewMat = new Float32Array(16);
      this.vpMat = new Float32Array(16);
      this.eyePos = [0, 0, 0];
      this.uniformData = new Float32Array(44);

      this._boundContextType = null;

      // WebGPU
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
      this.waterPipeline = null;
      this.gridBuf = null;
      this.waterBuf = null;
      this.gpuMeshes = {};

      // WebGL2
      this.gl = null;
      this.glMeshProg = null;
      this.glLineProg = null;
      this.glGridVao = null;
      this.glWaterVao = null;
      this.glMeshes = {};

      // 2D fallback
      this.ctx2d = null;

      this._bindEvents();
      this._init();
    }

    async _init() {
      let ok = await this._initWebGPU();
      if (!ok) {
        ok = this._initWebGL2();
      }
      if (!ok) {
        this._init2D();
      }
      this._resize();
      if (this.onBackend) {
        this.onBackend(this.backend);
      }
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
        const module = device.createShaderModule({ code: WGSL_SHADER });

        this.uniformBuffer = device.createBuffer({
          size: 176,
          usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
        });

        const bindGroupLayout = device.createBindGroupLayout({
          entries: [{ binding: 0, visibility: GPUShaderStage.VERTEX | GPUShaderStage.FRAGMENT, buffer: { type: "uniform" } }],
        });
        this.bindGroup = device.createBindGroup({
          layout: bindGroupLayout,
          entries: [{ binding: 0, resource: { buffer: this.uniformBuffer } }],
        });
        const pipelineLayout = device.createPipelineLayout({ bindGroupLayouts: [bindGroupLayout] });

        this.meshPipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: {
            module,
            entryPoint: "vsMesh",
            buffers: [{
              arrayStride: 32,
              attributes: [
                { shaderLocation: 0, offset: 0, format: "float32x3" },
                { shaderLocation: 1, offset: 12, format: "float32x3" },
                { shaderLocation: 2, offset: 24, format: "float32" },
                { shaderLocation: 3, offset: 28, format: "float32" },
              ],
            }],
          },
          fragment: { module, entryPoint: "fsMesh", targets: [{ format }] },
          primitive: { topology: "triangle-list", cullMode: "none" },
          depthStencil: { format: "depth24plus", depthWriteEnabled: true, depthCompare: "less" },
          multisample: { count: 4 },
        });

        const blendState = {
          color: { srcFactor: "src-alpha", dstFactor: "one-minus-src-alpha", operation: "add" },
          alpha: { srcFactor: "one", dstFactor: "one-minus-src-alpha", operation: "add" },
        };

        const lineBuffers = [{
          arrayStride: 16,
          attributes: [
            { shaderLocation: 0, offset: 0, format: "float32x3" },
            { shaderLocation: 1, offset: 12, format: "float32" },
          ],
        }];

        this.edgePipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: { module, entryPoint: "vsEdge", buffers: lineBuffers },
          fragment: { module, entryPoint: "fsEdge", targets: [{ format, blend: blendState }] },
          primitive: { topology: "line-list" },
          depthStencil: { format: "depth24plus", depthWriteEnabled: false, depthCompare: "less-equal" },
          multisample: { count: 4 },
        });

        this.gridPipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: { module, entryPoint: "vsGrid", buffers: lineBuffers },
          fragment: { module, entryPoint: "fsGrid", targets: [{ format, blend: blendState }] },
          primitive: { topology: "line-list" },
          depthStencil: { format: "depth24plus", depthWriteEnabled: false, depthCompare: "less-equal" },
          multisample: { count: 4 },
        });

        this.waterPipeline = device.createRenderPipeline({
          layout: pipelineLayout,
          vertex: { module, entryPoint: "vsWater", buffers: lineBuffers },
          fragment: { module, entryPoint: "fsWater", targets: [{ format, blend: blendState }] },
          primitive: { topology: "triangle-list", cullMode: "none" },
          depthStencil: { format: "depth24plus", depthWriteEnabled: false, depthCompare: "less-equal" },
          multisample: { count: 4 },
        });

        this.waterBuf = this._makeGPUBuffer(WATER_QUAD, GPUBufferUsage.VERTEX);
        this.gridBuf = this._makeGPUBuffer(GRID_LINES, GPUBufferUsage.VERTEX);
        for (const [id, m] of Object.entries(MESHES)) {
          this.gpuMeshes[id] = {
            vbuf: this._makeGPUBuffer(m.verts, GPUBufferUsage.VERTEX),
            ibuf: this._makeGPUBuffer(m.indices, GPUBufferUsage.INDEX),
            ebuf: this._makeGPUBuffer(m.edges, GPUBufferUsage.VERTEX),
            icount: m.indices.length,
            ecount: m.edges.length / 4,
          };
        }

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

    _makeGPUBuffer(typedArray, usage) {
      const size = Math.ceil(typedArray.byteLength / 4) * 4;
      const buf = this.device.createBuffer({ size, usage: usage | GPUBufferUsage.COPY_DST });
      this.device.queue.writeBuffer(buf, 0, typedArray);
      return buf;
    }

    _fallbackFromWebGPU() {
      this.device = null;
      this.context = null;
      this._replaceCanvas();
      if (!this._initWebGL2()) this._init2D();
      this._resize();
      if (this.onBackend) this.onBackend(this.backend);
    }

    // ---- Tier 2: WebGL2 hardware depth-buffered 3D renderer ----
    _initWebGL2() {
      try {
        const gl = this.canvas.getContext("webgl2", {
          antialias: true,
          alpha: false,
          depth: true,
          powerPreference: "high-performance",
        });
        if (!gl) return false;

        const meshProg = linkGL(gl, GL_MESH_VS, GL_MESH_FS);
        const lineProg = linkGL(gl, GL_LINE_VS, GL_LINE_FS);
        if (!meshProg || !lineProg) return false;

        this.gl = gl;
        this.glMeshProg = meshProg;
        this.glLineProg = lineProg;
        this._boundContextType = "webgl2";

        const makeLineVao = (arr) => {
          const vao = gl.createVertexArray();
          gl.bindVertexArray(vao);
          const vb = gl.createBuffer();
          gl.bindBuffer(gl.ARRAY_BUFFER, vb);
          gl.bufferData(gl.ARRAY_BUFFER, arr, gl.STATIC_DRAW);
          gl.enableVertexAttribArray(0);
          gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 16, 0);
          gl.enableVertexAttribArray(1);
          gl.vertexAttribPointer(1, 1, gl.FLOAT, false, 16, 12);
          gl.bindVertexArray(null);
          return vao;
        };

        this.glGridVao = makeLineVao(GRID_LINES);
        this.glWaterVao = makeLineVao(WATER_QUAD);

        for (const [id, m] of Object.entries(MESHES)) {
          const mvao = gl.createVertexArray();
          gl.bindVertexArray(mvao);
          const vb = gl.createBuffer();
          gl.bindBuffer(gl.ARRAY_BUFFER, vb);
          gl.bufferData(gl.ARRAY_BUFFER, m.verts, gl.STATIC_DRAW);
          gl.enableVertexAttribArray(0);
          gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 32, 0);
          gl.enableVertexAttribArray(1);
          gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 32, 12);
          gl.enableVertexAttribArray(2);
          gl.vertexAttribPointer(2, 1, gl.FLOAT, false, 32, 24);
          gl.enableVertexAttribArray(3);
          gl.vertexAttribPointer(3, 1, gl.FLOAT, false, 32, 28);
          const ib = gl.createBuffer();
          gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib);
          gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, m.indices, gl.STATIC_DRAW);
          gl.bindVertexArray(null);

          this.glMeshes[id] = {
            mvao,
            evao: makeLineVao(m.edges),
            icount: m.indices.length,
            ecount: m.edges.length / 4,
          };
        }

        this.backend = "webgl2";
        return true;
      } catch (_err) {
        return false;
      }
    }

    _init2D() {
      if (this._boundContextType && this._boundContextType !== "2d") {
        this._replaceCanvas();
      }
      this.ctx2d = this.canvas.getContext("2d");
      this._boundContextType = "2d";
      this.backend = "canvas2d";
    }

    _resize() {
      const rect = this.canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const w = Math.max(1, Math.round(rect.width * dpr));
      const h = Math.max(1, Math.round(rect.height * dpr));
      if (this.canvas.width === w && this.canvas.height === h && (this.backend !== "webgpu" || this.msaaTexture)) {
        return;
      }
      this.canvas.width = w;
      this.canvas.height = h;

      if (this.backend === "webgpu" && this.device && this.context) {
        this.context.configure({ device: this.device, format: this.format, alphaMode: "opaque" });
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
        this.msaaView = this.msaaTexture.createView();
        this.depthView = this.depthTexture.createView();
      }
      this.renderOnce();
      if (this.inView && this.docVisible && this.autoSpin) this._ensureFrame();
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
        this.targetPitch = clamp(this.targetPitch + dy * 0.007, 0.04, 1.38);
        this._ensureFrame();
      });

      const endDrag = () => { this.dragging = false; };
      c.addEventListener("pointerup", endDrag);
      c.addEventListener("pointercancel", endDrag);

      c.addEventListener("dblclick", () => {
        this.resetCamera();
      });

      c.addEventListener("wheel", (e) => {
        if (Math.abs(e.deltaY) < 1) return;
        e.preventDefault();
        this.zoomBy(e.deltaY > 0 ? 0.45 : -0.45);
      }, { passive: false });

      c.addEventListener("keydown", (e) => {
        if (e.key === "ArrowLeft") { e.preventDefault(); this.targetYaw -= 0.18; }
        else if (e.key === "ArrowRight") { e.preventDefault(); this.targetYaw += 0.18; }
        else if (e.key === "ArrowUp") { e.preventDefault(); this.targetPitch = clamp(this.targetPitch + 0.12, 0.04, 1.38); }
        else if (e.key === "ArrowDown") { e.preventDefault(); this.targetPitch = clamp(this.targetPitch - 0.12, 0.04, 1.38); }
        else if (e.key === "+" || e.key === "=") { e.preventDefault(); this.zoomBy(-0.5); }
        else if (e.key === "-" || e.key === "_") { e.preventDefault(); this.zoomBy(0.5); }
        else if (e.key === "r" || e.key === "R") { e.preventDefault(); this.resetCamera(); }
        else if (e.key === " ") { e.preventDefault(); this.setAutoSpin(!this.autoSpin); }
        this._ensureFrame();
      });
    }

    setMesh(meshId) {
      if (!MESHES[meshId]) return;
      this.meshId = meshId;
      this.mesh = MESHES[meshId];
      this.groupMask = [1, 1, 1, 1];
      this.target = [...this.mesh.target];
      if (!this.lockCamera) {
        this.targetYaw = this.mesh.yaw;
        this.targetPitch = this.mesh.pitch;
        this.targetDistance = this.mesh.distance;
      }
      this.sweepTime = reducedMotionQuery.matches ? 1.0 : 0.0;
      this._ensureFrame();
      if (this.onStateChange) this.onStateChange(this);
    }

    setLockCamera(flag) {
      this.lockCamera = Boolean(flag);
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
      if (!this.rafId) this._startLoop();
    }

    _startLoop() {
      if (this.rafId) return;
      this.lastTs = performance.now();
      const tick = (ts) => {
        this.rafId = 0;
        if (!this.inView || !this.docVisible || this.canvas.clientWidth === 0) return;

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

        const t0 = performance.now();
        this.renderOnce();
        this._frameMs = performance.now() - t0;
        if (this.onStats) {
          this._statsFrames++;
          if (!this._statsAt) this._statsAt = ts;
          const elapsed = ts - this._statsAt;
          if (elapsed >= 500) {
            const fps = Math.round((this._statsFrames * 1000) / Math.max(1, elapsed));
            let visTris = 0;
            for (let g = 0; g < 4; g++) {
              if (this.groupMask[g] > 0.5) visTris += (this.mesh.groupTris[g] || 0);
            }
            this.onStats({
              fps,
              frameMs: this._frameMs,
              triangles: visTris,
              backend: this.backend,
            });
            this._statsFrames = 0;
            this._statsAt = ts;
          }
        }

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

    _updateCamera(useOpenGLClip) {
      const w = this.canvas.width || 1;
      const h = this.canvas.height || 1;
      const cp = Math.cos(this.pitch);
      this.eyePos[0] = this.target[0] + Math.sin(this.yaw) * cp * this.distance;
      this.eyePos[1] = this.target[1] + Math.sin(this.pitch) * this.distance;
      this.eyePos[2] = this.target[2] + Math.cos(this.yaw) * cp * this.distance;

      if (useOpenGLClip) {
        perspectiveNO(this.projMat, (42 * Math.PI) / 180, w / h, 0.1, 60.0);
      } else {
        perspectiveZO(this.projMat, (42 * Math.PI) / 180, w / h, 0.1, 60.0);
      }
      lookAt(this.viewMat, this.eyePos, this.target, [0, 1, 0]);
      mulMat4(this.vpMat, this.projMat, this.viewMat);
    }

    renderOnce() {
      if (this.backend === "init") return;
      const preset = TIME_PRESETS[this.timeOfDay] || TIME_PRESETS.day;
      const isLight =
        document.documentElement.getAttribute("data-theme") === "light" ||
        (!document.documentElement.getAttribute("data-theme") && lightThemeQuery.matches);
      const bg = isLight ? preset.bgLight : preset.bgDark;

      if (this.backend === "webgpu") {
        this._updateCamera(false);
        this._renderWebGPU(preset, bg);
      } else if (this.backend === "webgl2") {
        this._updateCamera(true);
        this._renderWebGL2(preset, bg);
      } else {
        this._updateCamera(false);
        this._render2D(preset, bg);
      }
    }

    _renderWebGPU(preset, bg) {
      if (!this.device || !this.context || !this.msaaView || !this.depthView) return;
      const gpuMesh = this.gpuMeshes[this.meshId];
      if (!gpuMesh) return;

      const u = this.uniformData;
      u.set(this.vpMat, 0);
      u[16] = this.eyePos[0]; u[17] = this.eyePos[1]; u[18] = this.eyePos[2]; u[19] = 1.0;
      u[20] = preset.lightDir[0]; u[21] = preset.lightDir[1]; u[22] = preset.lightDir[2]; u[23] = 0.0;

      const modeVal = this.mode === "wireframe" ? 1.0 : this.mode === "normals" ? 2.0 : 0.0;
      const sweepEase = 1 - Math.pow(1 - this.sweepTime, 3);
      const sweepY = -0.1 + sweepEase * 2.5;
      const sweepActive = this.sweepTime < 0.99 ? 1.0 - this.sweepTime : 0.0;

      u[24] = modeVal; u[25] = sweepY; u[26] = sweepActive; u[27] = preset.ambient;
      u[28] = this.groupMask[0]; u[29] = this.groupMask[1]; u[30] = this.groupMask[2]; u[31] = this.groupMask[3];
      u[32] = preset.keyColor[0]; u[33] = preset.keyColor[1]; u[34] = preset.keyColor[2]; u[35] = 1.0;
      u[36] = preset.rimColor[0]; u[37] = preset.rimColor[1]; u[38] = preset.rimColor[2]; u[39] = 1.0;
      u[40] = bg[0]; u[41] = bg[1]; u[42] = bg[2]; u[43] = 1.0;

      this.device.queue.writeBuffer(this.uniformBuffer, 0, u);

      try {
        const currentTex = this.context.getCurrentTexture();
        const encoder = this.device.createCommandEncoder();
        const pass = encoder.beginRenderPass({
          colorAttachments: [{
            view: this.msaaView,
            resolveTarget: currentTex.createView(),
            clearValue: { r: bg[0], g: bg[1], b: bg[2], a: 1.0 },
            loadOp: "clear",
            storeOp: "discard",
          }],
          depthStencilAttachment: {
            view: this.depthView,
            depthClearValue: 1.0,
            depthLoadOp: "clear",
            depthStoreOp: "discard",
          },
        });

        pass.setBindGroup(0, this.bindGroup);
        pass.setPipeline(this.gridPipeline);
        pass.setVertexBuffer(0, this.gridBuf);
        pass.draw(GRID_LINES.length / 4);

        pass.setPipeline(this.meshPipeline);
        pass.setVertexBuffer(0, gpuMesh.vbuf);
        pass.setIndexBuffer(gpuMesh.ibuf, "uint32");
        pass.drawIndexed(gpuMesh.icount);

        pass.setPipeline(this.edgePipeline);
        pass.setVertexBuffer(0, gpuMesh.ebuf);
        pass.draw(gpuMesh.ecount);

        if (this.showWater && this.meshId === "block_grid_01" && this.waterPipeline) {
          pass.setPipeline(this.waterPipeline);
          pass.setVertexBuffer(0, this.waterBuf);
          pass.draw(6);
        }

        pass.end();
        this.device.queue.submit([encoder.finish()]);
      } catch (_err) {
        this._fallbackFromWebGPU();
      }
    }

    _renderWebGL2(preset, bg) {
      const gl = this.gl;
      const m = this.glMeshes[this.meshId];
      if (!gl || !m) return;

      const modeVal = this.mode === "wireframe" ? 1.0 : this.mode === "normals" ? 2.0 : 0.0;
      const sweepEase = 1 - Math.pow(1 - this.sweepTime, 3);
      const sweepY = -0.1 + sweepEase * 2.5;
      const sweepActive = this.sweepTime < 0.99 ? 1.0 - this.sweepTime : 0.0;

      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      gl.clearColor(bg[0], bg[1], bg[2], 1.0);
      gl.clearDepth(1.0);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.DEPTH_TEST);
      gl.depthFunc(gl.LEQUAL);

      // 1. Ground grid
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      gl.useProgram(this.glLineProg);
      gl.uniformMatrix4fv(gl.getUniformLocation(this.glLineProg, "uVP"), false, this.vpMat);
      gl.uniform4f(gl.getUniformLocation(this.glLineProg, "uGroupMask"), this.groupMask[0], this.groupMask[1], this.groupMask[2], this.groupMask[3]);
      gl.uniform4f(gl.getUniformLocation(this.glLineProg, "uParams"), modeVal, sweepY, sweepActive, preset.ambient);
      gl.uniform1f(gl.getUniformLocation(this.glLineProg, "uIsEdge"), 0.0);
      gl.uniform1f(gl.getUniformLocation(this.glLineProg, "uPassType"), 0.0);
      gl.bindVertexArray(this.glGridVao);
      gl.drawArrays(gl.LINES, 0, GRID_LINES.length / 4);

      // 2. Solid / depth-occluding triangles
      gl.disable(gl.BLEND);
      gl.depthMask(true);
      gl.useProgram(this.glMeshProg);
      gl.uniformMatrix4fv(gl.getUniformLocation(this.glMeshProg, "uVP"), false, this.vpMat);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uGroupMask"), this.groupMask[0], this.groupMask[1], this.groupMask[2], this.groupMask[3]);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uEye"), this.eyePos[0], this.eyePos[1], this.eyePos[2], 1.0);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uLightDir"), preset.lightDir[0], preset.lightDir[1], preset.lightDir[2], 0.0);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uParams"), modeVal, sweepY, sweepActive, preset.ambient);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uKeyCol"), preset.keyColor[0], preset.keyColor[1], preset.keyColor[2], 1.0);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uRimCol"), preset.rimColor[0], preset.rimColor[1], preset.rimColor[2], 1.0);
      gl.uniform4f(gl.getUniformLocation(this.glMeshProg, "uBgCol"), bg[0], bg[1], bg[2], 1.0);
      gl.bindVertexArray(m.mvao);
      gl.drawElements(gl.TRIANGLES, m.icount, gl.UNSIGNED_INT, 0);

      // 3. Depth-occluded structural edges
      gl.enable(gl.BLEND);
      gl.depthMask(false);
      gl.useProgram(this.glLineProg);
      gl.uniform1f(gl.getUniformLocation(this.glLineProg, "uIsEdge"), 1.0);
      gl.uniform1f(gl.getUniformLocation(this.glLineProg, "uPassType"), 1.0);
      gl.bindVertexArray(m.evao);
      gl.drawArrays(gl.LINES, 0, m.ecount);

      // 4. Optional water plane
      if (this.showWater && this.meshId === "block_grid_01") {
        gl.uniform1f(gl.getUniformLocation(this.glLineProg, "uIsEdge"), 0.0);
        gl.uniform1f(gl.getUniformLocation(this.glLineProg, "uPassType"), 2.0);
        gl.bindVertexArray(this.glWaterVao);
        gl.drawArrays(gl.TRIANGLES, 0, 6);
      }

      gl.depthMask(true);
      gl.bindVertexArray(null);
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

      if (this.showWater && this.meshId === "block_grid_01") {
        const corners = [
          this._project(-3.8, 0.07, -3.8, w, h),
          this._project(3.8, 0.07, -3.8, w, h),
          this._project(3.8, 0.07, 3.8, w, h),
          this._project(-3.8, 0.07, 3.8, w, h),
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

      // 2. Painter-sorted faces with integrated occluded outlines (no x-ray edge bleed!)
      const mesh = this.mesh;
      const verts = mesh.verts;
      const indices = mesh.indices;
      const lx = preset.lightDir[0], ly = preset.lightDir[1], lz = preset.lightDir[2];
      const llen = Math.hypot(lx, ly, lz) || 1;
      const nlx = lx / llen, nly = ly / llen, nlz = lz / llen;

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

        // Backface culling in screen space for clean solid rendering
        const area = (p1[0] - p0[0]) * (p2[1] - p0[1]) - (p1[1] - p0[1]) * (p2[0] - p0[0]);
        if (area >= 0) continue;

        const avgZ = (p0[2] + p1[2] + p2[2]) / 3;
        const nx = verts[i0 + 3], ny = verts[i0 + 4], nz = verts[i0 + 5];
        const tint = verts[i0 + 6];
        tris.push({ p0, p1, p2, avgZ, nx, ny, nz, tint });
      }

      tris.sort((a, b) => b.avgZ - a.avgZ);

      ctx.lineWidth = Math.max(1, w / 920);
      for (const t of tris) {
        ctx.beginPath();
        ctx.moveTo(t.p0[0], t.p0[1]);
        ctx.lineTo(t.p1[0], t.p1[1]);
        ctx.lineTo(t.p2[0], t.p2[1]);
        ctx.closePath();

        if (this.mode === "wireframe") {
          ctx.fillStyle = `rgb(${Math.round(bgR * 1.12)}, ${Math.round(bgG * 1.12)}, ${Math.round(bgB * 1.12)})`;
          ctx.fill();
          ctx.strokeStyle = "rgba(224, 176, 80, 0.72)";
          ctx.stroke();
          continue;
        }

        if (this.mode === "normals") {
          ctx.fillStyle = `rgb(${Math.round((t.nx * 0.5 + 0.5) * 240)},${Math.round((t.ny * 0.5 + 0.5) * 240)},${Math.round((t.nz * 0.5 + 0.5) * 240)})`;
          ctx.fill();
          continue;
        }

        const ndotl = Math.max(0, t.nx * nlx + t.ny * nly + t.nz * nlz);
        const hemi = t.ny * 0.5 + 0.5;
        const shade = preset.ambient + ndotl * 0.75 + hemi * 0.16;
        const r = clamp(Math.round((52 + t.tint * 110) * shade * preset.keyColor[0]), 0, 255);
        const g = clamp(Math.round((55 + t.tint * 100) * shade * preset.keyColor[1]), 0, 255);
        const bl = clamp(Math.round((64 + t.tint * 80) * shade * preset.keyColor[2]), 0, 255);
        ctx.fillStyle = `rgb(${r},${g},${bl})`;
        ctx.fill();
        ctx.strokeStyle = "rgba(224, 176, 80, 0.16)";
        ctx.stroke();
      }
    }
  }

  global.CrabViewport = CrabViewport;
  global.CRAB_MESHES = MESHES;
})(window);
