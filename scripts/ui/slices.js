// 9-slice / tile pieces for the in-game UI, drawn in GRAYSCALE so Roblox can tint them
// (ImageLabel.ImageColor3 multiplies: white -> the tint color, ink stays dark).
// Each piece: { name, w, h, center: [left, top, right, bottom] margins (1x px) | null, mode }.
// mode "slice" = ScaleType.Slice, "tile" = ScaleType.Tile, "fit" = ScaleType.Fit.
// render.py --slices renders every piece at 2x, crops it and writes src/client/UI/Slices.luau.
/* eslint-disable no-unused-vars */
const SLICES = (() => {
	const INK = "#1B1F3B";
	const W = 160, H = 56, S = 12; // toy design size (the slant scales with height via SliceScale)
	const toyPts = (x, y, w, h, s) => `${x + s},${y} ${x + w},${y} ${x + w - s},${y + h} ${x},${y + h}`;
	const inset = (x, y, w, h, s, d) => toyPts(x + d, y + d, w - 2 * d, h - 2 * d, (s * (h - 2 * d)) / h);
	let n = 0;
	const gid = () => `p${++n}`;
	function grad(stops) {
		const id = gid();
		return {
			id,
			def: `<linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1">${stops
				.map(([o, c, a]) => `<stop offset="${o}" stop-color="${c}" stop-opacity="${a ?? 1}"/>`)
				.join("")}</linearGradient>`,
		};
	}
	const bevel = grad([[0, "#FFFFFF", 0.75], [0.45, "#FFFFFF", 0], [0.6, "#000000", 0], [1, "#000000", 0.35]]);
	const gloss = grad([[0, "#FFFFFF", 0.6], [1, "#FFFFFF", 0.05]]);
	const rim = grad([[0, "#FFFFFF", 0.95], [1, "#FFFFFF", 0.35]]);
	const shared = bevel.def + gloss.def + rim.def;

	const pieces = {
		// --- slanted toy (buttons, tabs, plates, the close X) ---
		ToyTint: {
			w: W, h: H, center: [S + 6, H / 2 - 1, S + 6, H / 2 - 1], mode: "slice",
			draw() {
				const g = grad([[0, "#FFFFFF"], [0.55, "#E6E6E6"], [1, "#C4C4C4"]]);
				return g.def + `<polygon points="${toyPts(0, 0, W, H, S)}" fill="url(#${g.id})"/>`;
			},
		},
		ToyTop: {
			w: W, h: H, center: [S + 6, H / 2 - 1, S + 6, H / 2 - 1], mode: "slice",
			draw() {
				const c = gid(), c2 = gid();
				return (
					`<clipPath id="${c}"><polygon points="${inset(0, 0, W, H, S, 1.75)}"/></clipPath>` +
					`<clipPath id="${c2}"><polygon points="${inset(0, 0, W, H, S, 6)}"/></clipPath>` +
					`<polygon points="${inset(0, 0, W, H, S, 3.5)}" fill="none" stroke="url(#${bevel.id})" stroke-width="3.5" stroke-linejoin="round" clip-path="url(#${c})"/>` +
					`<rect x="0" y="4" width="${W}" height="${H * 0.38}" fill="url(#${gloss.id})" clip-path="url(#${c2})"/>` +
					`<polygon points="${inset(0, 0, W, H, S, 1.75)}" fill="none" stroke="${INK}" stroke-width="3.5" stroke-linejoin="round"/>`
				);
			},
		},
		// lip under the face (tinted with the button color) + hard drop shadow below it
		ToyBase: {
			w: W, h: H + 5, center: [S + 6, H / 2 - 1, S + 6, H / 2 + 4], mode: "slice",
			draw() {
				const g = grad([[0, "#A8A8A8"], [1, "#7A7A7A"]]);
				return (
					g.def +
					`<polygon points="${inset(0, 5, W, H, S, 1.75)}" fill="#000000" fill-opacity="0.45" stroke="#000000" stroke-opacity="0.45" stroke-width="3.5" stroke-linejoin="round"/>` +
					`<polygon points="${inset(0, 0, W, H, S, 1.75)}" fill="url(#${g.id})" stroke="${INK}" stroke-width="3.5" stroke-linejoin="round"/>`
				);
			},
		},
		// --- window (menus, the Bag): colored frame, navy body, colored header band ---
		WinFrame: {
			w: 200, h: 200, center: [20, 20, 20, 20], mode: "slice",
			draw() {
				const g = grad([[0, "#FFFFFF"], [1, "#A6A6A6"]]);
				return g.def + `<rect x="0" y="0" width="200" height="200" rx="14" fill="url(#${g.id})"/>`;
			},
		},
		WinBody: {
			w: 200, h: 200, center: [30, 64, 30, 30], mode: "slice",
			draw() {
				const body = grad([[0, "#2C3463"], [1, "#161B3A"]]);
				const top = grad([[0, "#000000", 0.5], [1, "#000000", 0]]);
				const edge = gid();
				return (
					body.def + top.def +
					`<clipPath id="${edge}"><rect x="9" y="9" width="182" height="182" rx="7"/></clipPath>` +
					`<rect x="9" y="9" width="182" height="182" rx="7" fill="url(#${body.id})"/>` +
					// inner edge shading (reads as a recessed body)
					`<rect x="9" y="9" width="182" height="182" rx="7" fill="none" stroke="#000000" stroke-opacity="0.22" stroke-width="16" clip-path="url(#${edge})"/>` +
					// shadow under the header band
					`<rect x="9" y="40" width="182" height="20" fill="url(#${top.id})" clip-path="url(#${edge})"/>`
				);
			},
		},
		WinBand: {
			w: 200, h: 200, center: [30, 64, 30, 30], mode: "slice",
			draw() {
				const c = gid();
				return (
					`<clipPath id="${c}"><rect x="9" y="9" width="182" height="182" rx="7"/></clipPath>` +
					`<rect x="9" y="9" width="182" height="30" fill="#FFFFFF" clip-path="url(#${c})"/>`
				);
			},
		},
		WinTop: {
			w: 200, h: 200, center: [30, 64, 30, 30], mode: "slice",
			draw() {
				return (
					`<rect x="2.5" y="2.5" width="195" height="195" rx="12" fill="none" stroke="url(#${bevel.id})" stroke-width="3"/>` +
					`<line x1="9" y1="40.5" x2="191" y2="40.5" stroke="${INK}" stroke-width="3"/>` +
					`<rect x="9" y="9" width="182" height="182" rx="7" fill="none" stroke="${INK}" stroke-width="3"/>` +
					`<rect x="2.5" y="2.5" width="195" height="195" rx="12" fill="none" stroke="${INK}" stroke-width="5"/>`
				);
			},
		},
		// --- square item tile (Bag / Forge slots), tinted with the rarity color ---
		TileTint: {
			w: 96, h: 96, center: [14, 14, 14, 14], mode: "slice",
			draw() {
				const g = grad([[0, "#FFFFFF"], [0.5, "#E0E0E0"], [1, "#B5B5B5"]]);
				return g.def + `<rect x="0" y="0" width="96" height="96" rx="9" fill="url(#${g.id})"/>`;
			},
		},
		TileTop: {
			w: 96, h: 96, center: [14, 14, 14, 14], mode: "slice",
			draw() {
				return (
					`<rect x="4.5" y="4.5" width="87" height="87" rx="6" fill="none" stroke="url(#${rim.id})" stroke-width="3"/>` +
					`<rect x="1.75" y="1.75" width="92.5" height="92.5" rx="8" fill="none" stroke="${INK}" stroke-width="3.5"/>`
				);
			},
		},
		// recessed slot / well (empty tiles, sunken areas): dark fill, inner top shadow, ink edge
		Well: {
			w: 96, h: 96, center: [14, 18, 14, 14], mode: "slice",
			draw() {
				const top = grad([[0, "#000000", 0.55], [1, "#000000", 0]]);
				const c = gid();
				return (
					top.def +
					`<clipPath id="${c}"><rect x="0" y="0" width="96" height="96" rx="9"/></clipPath>` +
					`<rect x="0" y="0" width="96" height="96" rx="9" fill="${INK}" fill-opacity="0.7"/>` +
					`<rect x="0" y="0" width="96" height="16" fill="url(#${top.id})" clip-path="url(#${c})"/>` +
					`<rect x="1.5" y="1.5" width="93" height="93" rx="8" fill="none" stroke="${INK}" stroke-width="3"/>`
				);
			},
		},
		// --- tiling textures ---
		Stripes: {
			w: 24, h: 24, center: null, mode: "tile",
			draw() {
				// "/" band where (x + y) mod 24 < 9: seamless when tiled
				return `<polygon points="0,0 9,0 0,9" fill="#FFFFFF"/><polygon points="24,0 24,9 9,24 0,24" fill="#FFFFFF"/>`;
			},
		},
		Checker: {
			w: 24, h: 24, center: null, mode: "tile",
			draw() {
				return `<rect width="12" height="12" fill="#FFFFFF"/><rect x="12" y="12" width="12" height="12" fill="#FFFFFF"/>`;
			},
		},
		Stitch: {
			w: 18, h: 6, center: null, mode: "tile",
			draw() {
				return `<rect x="1" y="1.5" width="10" height="3" rx="1.5" fill="#FFFFFF"/>`;
			},
		},
		// --- the close X glyph (white with ink outline) ---
		CloseX: {
			w: 48, h: 48, center: null, mode: "fit",
			draw() {
				const d = "M 13 13 L 35 35 M 35 13 L 13 35";
				return (
					`<path d="${d}" stroke="${INK}" stroke-width="13" stroke-linecap="round" transform="translate(0 2)"/>` +
					`<path d="${d}" stroke="${INK}" stroke-width="13" stroke-linecap="round"/>` +
					`<path d="${d}" stroke="#FFFFFF" stroke-width="7" stroke-linecap="round"/>`
				);
			},
		},
	};

	// Lays every piece out in one column (2 px gap) and returns { layout, svg }.
	function atlas() {
		let y = 0, width = 0;
		const layout = [];
		let body = "";
		for (const [name, p] of Object.entries(pieces)) {
			body += `<g transform="translate(0 ${y})">${p.draw()}</g>`;
			layout.push({ name, x: 0, y, w: p.w, h: p.h, center: p.center, mode: p.mode });
			y += p.h + 4;
			width = Math.max(width, p.w);
		}
		const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${y}" viewBox="0 0 ${width} ${y}"><defs>${shared}</defs>${body}</svg>`;
		return { layout, svg, width, height: y };
	}
	return { pieces, atlas };
})();
