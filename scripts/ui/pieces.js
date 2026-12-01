// Shardfall UI pieces as SVG strings (angular simulator style, owner refs 2026-12-01).
// Every piece is built in depth layers: hard drop shadow -> darker lip -> gradient face ->
// texture (stripes / checker / rays) -> bevel (light top edge, dark bottom edge) -> gloss -> ink outline.
// UI.svg(w, h, body) wraps markup with the shared <defs>. Rendered by scripts/ui/render.py.
/* eslint-disable no-unused-vars */
const UI = (() => {
	const P = {
		ink: "#1B1F3B",
		dark: "#161B3A",
		navy: "#232A52",
		accent: "#6A5BFF",
		go: "#3FD16A",
		gold: "#FFC21F",
		danger: "#FF4257",
		light: "#F3F5F9",
		pink: "#FF5FA8",
		teal: "#1FB5A4",
		cyan: "#3DF2FF",
		mint: "#3BE37A",
		muted: "#AEB3D6",
		rarity: { Common: "#E3E7EF", Magic: "#3D8BFF", Rare: "#FFD23F", Legendary: "#FF9A1F" },
	};
	const ICONS = "../../assets/icons/";
	const OUTLINE = 3.5;
	let uid = 0;
	const id = (p) => `${p}${++uid}`;
	let defs = [];

	const toRgb = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
	const toHex = (c) => "#" + c.map((v) => Math.round(Math.max(0, Math.min(255, v))).toString(16).padStart(2, "0")).join("");
	const mix = (a, b, k) => {
		const x = toRgb(a), y = toRgb(b);
		return toHex(x.map((v, i) => v + (y[i] - v) * k));
	};
	const lighten = (c, k) => mix(c, "#FFFFFF", k);
	const darken = (c, k) => mix(c, "#000000", k);

	const slantPts = (x, y, w, h, s) => `${x + s},${y} ${x + w},${y} ${x + w - s},${y + h} ${x},${y + h}`;
	// The same parallelogram shrunk by `d` on every side (keeps the slope).
	const insetSlant = (x, y, w, h, s, d) => slantPts(x + d, y + d, w - 2 * d, h - 2 * d, s * (h - 2 * d) / h);

	function vgrad(top, bottom, stops) {
		const g = id("g");
		const s = stops || [[0, top, 1], [1, bottom, 1]];
		defs.push(
			`<linearGradient id="${g}" x1="0" y1="0" x2="0" y2="1">${s
				.map(([o, c, a]) => `<stop offset="${o}" stop-color="${c}" stop-opacity="${a ?? 1}"/>`)
				.join("")}</linearGradient>`,
		);
		return `url(#${g})`;
	}
	function clip(shape) {
		const c = id("c");
		defs.push(`<clipPath id="${c}">${shape}</clipPath>`);
		return `url(#${c})`;
	}

	// Outlined game text: ink outline under the fill (paint-order) + hard ink drop.
	function text(str, x, y, size, o = {}) {
		const fill = o.fill || "#FFFFFF";
		const anchor = o.anchor || "middle";
		const font = o.body ? "Builder Sans" : "Fredoka One";
		const weight = o.body ? 700 : 400;
		const outline = o.outline ?? !o.body;
		const sw = o.sw ?? Math.max(4, size / 3.4);
		const drop = o.drop ?? (outline ? Math.max(2, size / 9) : 0);
		const base = `x="${x}" font-family="${font}" font-weight="${weight}" font-size="${size}" text-anchor="${anchor}" dominant-baseline="central"`;
		let out = "";
		if (drop) out += `<text ${base} y="${y + drop}" fill="${P.ink}" stroke="${P.ink}" stroke-width="${sw}" stroke-linejoin="round">${str}</text>`;
		out += outline
			? `<text ${base} y="${y}" fill="${fill}" stroke="${P.ink}" stroke-width="${sw}" stroke-linejoin="round" paint-order="stroke">${str}</text>`
			: `<text ${base} y="${y}" fill="${fill}">${str}</text>`;
		return out;
	}

	const icon = (name, x, y, s) =>
		`<image href="${ICONS}${name}.png" x="${x}" y="${y}" width="${s}" height="${s}" filter="url(#iconDrop)"/>`;

	// Parallelogram toy button / plate.
	function slantToy(x, y, w, h, color, o = {}) {
		const s = o.s ?? 12, lip = o.lip ?? 7, fh = h - lip;
		const inner = clip(`<polygon points="${insetSlant(x, y, w, fh, s, OUTLINE / 2)}"/>`);
		let out = "";
		if (o.shadow !== false) out += `<polygon points="${slantPts(x, y + lip + 4, w, fh, s)}" fill="${P.ink}" fill-opacity="0.45" stroke="${P.ink}" stroke-opacity="0.45" stroke-width="${OUTLINE}" stroke-linejoin="round"/>`;
		out += `<polygon points="${slantPts(x, y + lip, w, fh, s)}" fill="${vgrad(darken(color, 0.32), darken(color, 0.5))}" stroke="${P.ink}" stroke-width="${OUTLINE}" stroke-linejoin="round"/>`;
		out += `<polygon points="${slantPts(x, y, w, fh, s)}" fill="${vgrad(null, null, [[0, lighten(color, 0.28)], [0.55, color], [1, darken(color, 0.12)]])}"/>`;
		if (o.stripes !== false) out += `<rect x="${x}" y="${y}" width="${w}" height="${fh}" fill="url(#stripes)" clip-path="${inner}"/>`;
		// bevel: bright top edge fading out, dark bottom edge
		out += `<polygon points="${insetSlant(x, y, w, fh, s, 3.5)}" fill="none" stroke="url(#bevel)" stroke-width="3.5" stroke-linejoin="round" clip-path="${inner}"/>`;
		out += `<rect x="${x}" y="${y + 4}" width="${w}" height="${fh * (o.gloss ?? 0.38)}" fill="url(#gloss)" clip-path="${clip(`<polygon points="${insetSlant(x, y, w, fh, s, 6)}"/>`)}"/>`;
		out += `<polygon points="${slantPts(x, y, w, fh, s)}" fill="none" stroke="${P.ink}" stroke-width="${OUTLINE}" stroke-linejoin="round"/>`;
		return out;
	}

	function button(x, y, w, h, color, label, o = {}) {
		const lip = o.lip ?? 7;
		let out = slantToy(x, y, w, h, color, o);
		const dark = color === P.light;
		out += text(label, x + w / 2, y + (h - lip) / 2, o.size ?? 26, dark ? { fill: P.ink, outline: false } : {});
		return out;
	}

	// Unselected tab: recessed slanted slot.
	function tabIdle(x, y, w, h, label, s = 12) {
		const cp = clip(`<polygon points="${slantPts(x, y, w, h, s)}"/>`);
		let out = `<polygon points="${slantPts(x, y, w, h, s)}" fill="${P.dark}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h * 0.35}" fill="${vgrad(null, null, [[0, "#000", 0.5], [1, "#000", 0]])}" clip-path="${cp}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="url(#stripesFaint)" clip-path="${cp}"/>`;
		out += `<polygon points="${slantPts(x, y, w, h, s)}" fill="none" stroke="${P.ink}" stroke-width="${OUTLINE}" stroke-linejoin="round"/>`;
		out += `<line x1="${x + 4}" y1="${y + h + 2.5}" x2="${x + w - s}" y2="${y + h + 2.5}" stroke="#FFFFFF" stroke-opacity="0.12" stroke-width="2"/>`;
		out += text(label, x + w / 2, y + h / 2 + 1, 22, { fill: "#8A8FB0", drop: 0 });
		return out;
	}

	function closeX(x, y, size = 70) {
		let out = slantToy(x, y, size + 2, size, P.accent, { s: 10 });
		const cx = x + size / 2 + 1, cy = y + (size - 7) / 2, r = size * 0.2;
		const d = `M ${cx - r} ${cy - r} L ${cx + r} ${cy + r} M ${cx + r} ${cy - r} L ${cx - r} ${cy + r}`;
		out += `<path d="${d}" stroke="${P.ink}" stroke-width="${size * 0.24}" stroke-linecap="round" transform="translate(0 3)"/>`;
		out += `<path d="${d}" stroke="${P.ink}" stroke-width="${size * 0.24}" stroke-linecap="round"/>`;
		out += `<path d="${d}" stroke="#FFFFFF" stroke-width="${size * 0.14}" stroke-linecap="round"/>`;
		return out;
	}

	// Recessed area: dark fill, inner shadow at the top, faint highlight along the bottom lip.
	function well(x, y, w, h, o = {}) {
		const rx = o.rx ?? 10;
		const cp = clip(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${rx}"/>`);
		let out = `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${rx}" fill="${o.fill || P.ink}" fill-opacity="${o.opacity ?? 0.6}"/>`;
		if (o.tint) out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="${vgrad(null, null, [[0, o.tint, 0.55], [0.5, o.tint, 0.08], [1, o.tint, 0]])}" clip-path="${cp}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="16" fill="${vgrad(null, null, [[0, "#000", 0.55], [1, "#000", 0]])}" clip-path="${cp}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="url(#stripesFaint)" clip-path="${cp}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${rx}" fill="none" stroke="${o.stroke || P.ink}" stroke-width="${o.strokeWidth ?? 3}"/>`;
		out += `<line x1="${x + rx}" y1="${y + h + 2.5}" x2="${x + w - rx}" y2="${y + h + 2.5}" stroke="#FFFFFF" stroke-opacity="0.12" stroke-width="2"/>`;
		return out;
	}

	// Sunburst behind a featured item.
	function rays(cx, cy, r, color, n = 16, opacity = 0.35) {
		let d = "";
		for (let i = 0; i < n; i++) {
			const a0 = (i / n) * Math.PI * 2, a1 = ((i + 0.5) / n) * Math.PI * 2;
			d += `M ${cx} ${cy} L ${cx + Math.cos(a0) * r} ${cy + Math.sin(a0) * r} L ${cx + Math.cos(a1) * r} ${cy + Math.sin(a1) * r} Z `;
		}
		const g = id("rg");
		defs.push(`<radialGradient id="${g}"><stop offset="0" stop-color="${color}" stop-opacity="${opacity}"/><stop offset="1" stop-color="${color}" stop-opacity="0"/></radialGradient>`);
		return `<path d="${d}" fill="url(#${g})"/>`;
	}

	// Square item tile: shadow, rarity gradient, checker, bottom shade, bevel rim, ink outline.
	function tile(x, y, s, rarity, o = {}) {
		const shape = `<rect x="${x}" y="${y}" width="${s}" height="${s}" rx="9"/>`;
		const cp = clip(shape);
		let out = "";
		if (!rarity) return well(x, y, s, s, { rx: 9, fill: P.dark, opacity: 0.85 });
		const c = P.rarity[rarity];
		out += `<rect x="${x}" y="${y + 5}" width="${s}" height="${s}" rx="9" fill="${P.ink}" fill-opacity="0.6"/>`;
		out += `<rect x="${x}" y="${y}" width="${s}" height="${s}" rx="9" fill="${vgrad(null, null, [[0, lighten(c, 0.4)], [0.5, c], [1, darken(c, 0.18)]])}"/>`;
		out += `<rect x="${x}" y="${y}" width="${s}" height="${s}" fill="url(#checker)" clip-path="${cp}"/>`;
		if (o.glow) out += rays(x + s / 2, y + s * 0.45, s * 0.75, "#FFFFFF", 14, 0.5);
		out += `<rect x="${x}" y="${y + s * 0.55}" width="${s}" height="${s * 0.45}" fill="${vgrad(null, null, [[0, "#000", 0], [1, "#000", 0.25]])}" clip-path="${cp}"/>`;
		if (o.icon) out += icon(o.icon, x + s * 0.17, y + s * 0.07, s * 0.66);
		out += `<rect x="${x + 4.5}" y="${y + 4.5}" width="${s - 9}" height="${s - 9}" rx="6" fill="none" stroke="url(#rim)" stroke-width="3"/>`;
		out += `<rect x="${x}" y="${y}" width="${s}" height="${s}" rx="9" fill="none" stroke="${P.ink}" stroke-width="${OUTLINE}"/>`;
		if (o.level) out += text(`Lv ${o.level}`, x + 9, y + s - 15, Math.max(16, Math.round(s * 0.17)), { anchor: "start" });
		if (o.selected) {
			out += `<rect x="${x - 6}" y="${y - 6}" width="${s + 12}" height="${s + 17}" rx="14" fill="none" stroke="${P.ink}" stroke-width="10"/>`;
			out += `<rect x="${x - 6}" y="${y - 6}" width="${s + 12}" height="${s + 17}" rx="14" fill="none" stroke="#FFFFFF" stroke-width="5"/>`;
		}
		if (o.equipped) out += check(x + s / 2 - 13, y - 15);
		return out;
	}

	function check(x, y) {
		const d = `M ${x + 5} ${y + 13} L ${x + 11} ${y + 19} L ${x + 22} ${y + 6}`;
		return (
			`<path d="${d}" fill="none" stroke="${P.ink}" stroke-width="11" stroke-linecap="round" stroke-linejoin="round"/>` +
			`<path d="${d}" fill="none" stroke="${P.mint}" stroke-width="5.5" stroke-linecap="round" stroke-linejoin="round"/>`
		);
	}

	function namePlate(x, y, w, color, label, size = 20) {
		return slantToy(x, y, w, 42, color, { s: 10, lip: 6 }) + text(label, x + w / 2, y + 18, size);
	}

	// Dark slanted counter with an icon bursting out of the left end and a green + toy.
	function currency(x, y, iconName, value, w = 320) {
		const pts = slantPts(x + 30, y + 10, w - 30, 54, 14);
		const cp = clip(`<polygon points="${pts}"/>`);
		let out = "";
		out += `<polygon points="${slantPts(x + 30, y + 16, w - 30, 54, 14)}" fill="${P.ink}" fill-opacity="0.5"/>`;
		out += `<polygon points="${pts}" fill="${vgrad(lighten(P.dark, 0.12), P.dark)}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="70" fill="url(#stripesFaint)" clip-path="${cp}"/>`;
		out += `<polygon points="${insetSlant(x + 30, y + 10, w - 30, 54, 14, 3.5)}" fill="none" stroke="url(#bevelSoft)" stroke-width="3" clip-path="${cp}"/>`;
		out += `<polygon points="${pts}" fill="none" stroke="${P.ink}" stroke-width="${OUTLINE}" stroke-linejoin="round"/>`;
		out += icon(iconName, x - 4, y - 6, 76);
		out += text(value, x + w - 76, y + 36, 30, { anchor: "end" });
		out += slantToy(x + w - 64, y + 13, 50, 48, P.go, { s: 8, lip: 5, stripes: false, shadow: false });
		out += text("+", x + w - 38, y + 33, 34);
		return out;
	}

	// Bottom nav: colored slanted toy, icon popping above it, dark name plate hanging off the bottom.
	function navButton(x, y, color, iconName, label, o = {}) {
		let out = slantToy(x, y + 24, 112, 104, color, { s: 10 });
		out += rays(x + 56, y + 62, 60, "#FFFFFF", 12, 0.3);
		out += icon(iconName, x + 10, y - 8, 96);
		out += namePlate(x + 6, y + 96, 100, "#2B3170", label, 21);
		if (o.badge) {
			out += `<circle cx="${x + 104}" cy="${y + 26}" r="15" fill="${P.danger}" stroke="${P.ink}" stroke-width="${OUTLINE}"/>`;
			out += text(String(o.badge), x + 104, y + 26, 18, { drop: 0 });
		}
		return out;
	}

	// Window: ink outline -> thick striped colored frame with bevel -> recessed navy body with a
	// striped header band and stitching, vignette; slanted header plate whose icon breaks out of it;
	// slanted X overhanging the top-right corner.
	function window_(x, y, w, h, title, iconName, color = P.accent) {
		const F = 9; // frame thickness
		const outer = clip(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="14"/>`);
		const bx = x + F, by = y + F, bw = w - 2 * F, bh = h - 2 * F;
		const body = clip(`<rect x="${bx}" y="${by}" width="${bw}" height="${bh}" rx="7"/>`);
		let out = "";
		out += `<rect x="${x}" y="${y + 12}" width="${w}" height="${h}" rx="14" fill="${P.ink}" fill-opacity="0.75"/>`;
		// frame
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="14" fill="${vgrad(null, null, [[0, lighten(color, 0.25)], [1, darken(color, 0.3)]])}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="url(#stripes)" clip-path="${outer}"/>`;
		out += `<rect x="${x + 2.5}" y="${y + 2.5}" width="${w - 5}" height="${h - 5}" rx="12" fill="none" stroke="url(#bevel)" stroke-width="3"/>`;
		// body
		out += `<rect x="${bx}" y="${by}" width="${bw}" height="${bh}" rx="7" fill="${vgrad(null, null, [[0, mix(P.navy, color, 0.15)], [1, P.dark]])}"/>`;
		out += `<rect x="${bx}" y="${by}" width="${bw}" height="${bh}" fill="url(#stripesFaint)" clip-path="${body}"/>`;
		out += `<rect x="${bx}" y="${by}" width="${bw}" height="${bh}" fill="url(#vignette)" clip-path="${body}"/>`;
		// header band with stitching
		out += `<rect x="${bx}" y="${by}" width="${bw}" height="30" fill="${vgrad(null, null, [[0, color, 0.55], [1, color, 0.25]])}" clip-path="${body}"/>`;
		out += `<rect x="${bx}" y="${by}" width="${bw}" height="30" fill="url(#stripes)" clip-path="${body}"/>`;
		out += `<line x1="${bx}" y1="${by + 30}" x2="${bx + bw}" y2="${by + 30}" stroke="${P.ink}" stroke-width="3"/>`;
		out += `<line x1="${x + 320}" y1="${by + 14}" x2="${x + w - 96}" y2="${by + 14}" stroke="#FFFFFF" stroke-opacity="0.55" stroke-width="3" stroke-dasharray="10 8" stroke-linecap="round"/>`;
		out += `<rect x="${bx}" y="${by + 31}" width="${bw}" height="18" fill="${vgrad(null, null, [[0, "#000", 0.45], [1, "#000", 0]])}" clip-path="${body}"/>`;
		out += `<rect x="${bx}" y="${by}" width="${bw}" height="${bh}" rx="7" fill="none" stroke="${P.ink}" stroke-width="3"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="14" fill="none" stroke="${P.ink}" stroke-width="5"/>`;
		// header plate + breakout icon + title
		out += rays(x + 36, y - 6, 110, "#FFFFFF", 14, 0.18);
		out += slantToy(x + 36, y - 44, 290, 86, lighten(color, 0.12), { s: 18, lip: 9 });
		out += icon(iconName, x - 22, y - 64, 118);
		out += text(title, x + 104, y - 8, 50, { anchor: "start" });
		out += closeX(x + w - 52, y - 30, 72);
		return out;
	}

	function bar(x, y, w, h, frac, color, label) {
		const cp = clip(`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${h / 2}"/>`);
		let out = `<rect x="${x}" y="${y + 4}" width="${w}" height="${h}" rx="${h / 2}" fill="${P.ink}" fill-opacity="0.5"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${h / 2}" fill="${P.dark}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h * 0.4}" fill="${vgrad(null, null, [[0, "#000", 0.5], [1, "#000", 0]])}" clip-path="${cp}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w * frac}" height="${h}" fill="${vgrad(null, null, [[0, lighten(color, 0.45)], [0.5, color], [1, darken(color, 0.2)]])}" clip-path="${cp}"/>`;
		out += `<rect x="${x}" y="${y}" width="${w * frac}" height="${h}" fill="url(#stripes)" clip-path="${cp}"/>`;
		out += `<rect x="${x + 6}" y="${y + 3}" width="${w * frac - 12}" height="${h * 0.28}" rx="${h * 0.14}" fill="#FFFFFF" fill-opacity="0.45"/>`;
		out += `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${h / 2}" fill="none" stroke="${P.ink}" stroke-width="${OUTLINE}"/>`;
		if (label) out += text(label, x + w / 2, y + h / 2, h * 0.62);
		return out;
	}

	function svg(w, h, body) {
		const shared = `
			<pattern id="stripes" width="22" height="22" patternUnits="userSpaceOnUse" patternTransform="rotate(30)"><rect width="10" height="22" fill="#FFFFFF" fill-opacity="0.2"/></pattern>
			<pattern id="stripesFaint" width="30" height="30" patternUnits="userSpaceOnUse" patternTransform="rotate(30)"><rect width="13" height="30" fill="#FFFFFF" fill-opacity="0.035"/></pattern>
			<pattern id="checker" width="24" height="24" patternUnits="userSpaceOnUse"><rect width="12" height="12" fill="#FFFFFF" fill-opacity="0.18"/><rect x="12" y="12" width="12" height="12" fill="#FFFFFF" fill-opacity="0.18"/></pattern>
			<linearGradient id="gloss" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.6"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0.05"/></linearGradient>
			<linearGradient id="bevel" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.75"/><stop offset="0.45" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="0.6" stop-color="#000000" stop-opacity="0"/><stop offset="1" stop-color="#000000" stop-opacity="0.35"/></linearGradient>
			<linearGradient id="bevelSoft" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.25"/><stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/><stop offset="1" stop-color="#000000" stop-opacity="0.3"/></linearGradient>
			<linearGradient id="rim" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF" stop-opacity="0.95"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0.35"/></linearGradient>
			<radialGradient id="vignette" cx="0.5" cy="0.45" r="0.75"><stop offset="0.55" stop-color="#000000" stop-opacity="0"/><stop offset="1" stop-color="#000000" stop-opacity="0.4"/></radialGradient>
			<filter id="iconDrop" x="-10%" y="-10%" width="120%" height="125%"><feDropShadow dx="0" dy="3" stdDeviation="0" flood-color="${P.ink}" flood-opacity="0.55"/></filter>`;
		const out = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><defs>${shared}${defs.join("")}</defs>${body}</svg>`;
		defs = [];
		return out;
	}

	return { P, mix, lighten, darken, slantPts, vgrad, clip, text, icon, slantToy, button, tabIdle, closeX, well, rays, tile, check, namePlate, currency, navButton, window: window_, bar, svg };
})();
