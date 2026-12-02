// Our own icon art (things the dobo_ui pack lacks), drawn as SVG in a 256x256 box.
// `python scripts/ui/render.py --own-icons` renders them to assets/icons/_own/<Name>.png; then
// scripts/icons/recolor_pack.py adds the shared ink outline + drop like every pack icon.
// Colored art keeps its colors; art drawn in white/grey is recolored (skill icons -> Player Cyan).
/* eslint-disable no-unused-vars */
const OWN_ICONS = (() => {
	const INK = "#1B1F3B";
	const L = `stroke="${INK}" stroke-width="7" stroke-linejoin="round" stroke-linecap="round"`;
	let n = 0;
	const defs = [];
	function grad(top, bottom) {
		const id = `og${++n}`;
		defs.push(`<linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${top}"/><stop offset="1" stop-color="${bottom}"/></linearGradient>`);
		return `url(#${id})`;
	}
	const shine = (x, y, w, h, r = 0) =>
		`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="#FFFFFF" opacity="0.45"/>`;
	const star = (cx, cy, r, fill, extra = "") => {
		let p = "";
		for (let i = 0; i < 10; i++) {
			const a = -Math.PI / 2 + (i * Math.PI) / 5, rr = i % 2 ? r * 0.45 : r;
			p += `${(cx + Math.cos(a) * rr).toFixed(1)},${(cy + Math.sin(a) * rr).toFixed(1)} `;
		}
		return `<polygon points="${p}" fill="${fill}" ${extra}/>`;
	};

	function medal(top, bottom, label) {
		return (
			`<polygon points="70,8 116,8 140,96 104,110" fill="#3D8BFF" ${L}/>` +
			`<polygon points="186,8 140,8 116,96 152,110" fill="#FF5FA8" ${L}/>` +
			`<circle cx="128" cy="160" r="80" fill="${grad(top, bottom)}" ${L}/>` +
			`<circle cx="128" cy="160" r="58" fill="none" stroke="#FFFFFF" stroke-width="6" opacity="0.6"/>` +
			`<text x="128" y="164" font-family="Fredoka One" font-size="92" text-anchor="middle" dominant-baseline="central" fill="#FFFFFF" stroke="${INK}" stroke-width="14" stroke-linejoin="round" paint-order="stroke">${label}</text>` +
			shine(78, 98, 40, 14, 7)
		);
	}

	const icons = {
		// 1st place: a gold cup (pack only has rosettes)
		IconTrophy() {
			const gold = grad("#FFE680", "#F2A20C");
			return (
				`<path d="M78 62 C26 58 30 132 92 136" fill="none" stroke="${INK}" stroke-width="26" stroke-linecap="round"/>` +
				`<path d="M178 62 C230 58 226 132 164 136" fill="none" stroke="${INK}" stroke-width="26" stroke-linecap="round"/>` +
				`<path d="M78 62 C26 58 30 132 92 136" fill="none" stroke="#F5B623" stroke-width="13" stroke-linecap="round"/>` +
				`<path d="M178 62 C230 58 226 132 164 136" fill="none" stroke="#F5B623" stroke-width="13" stroke-linecap="round"/>` +
				`<rect x="110" y="150" width="36" height="44" fill="#E08E0B" ${L}/>` +
				`<rect x="72" y="190" width="112" height="36" rx="10" fill="#C9790A" ${L}/>` +
				`<path d="M66 36 H190 V92 C190 140 162 166 128 166 C94 166 66 140 66 92 Z" fill="${gold}" ${L}/>` +
				star(128, 96, 30, "#FFFFFF", `opacity="0.9"`) +
				shine(82, 46, 18, 70, 9)
			);
		},
		// combat power: a lightning bolt (the sword is the weapon slot)
		IconPower() {
			return (
				`<polygon points="156,14 58,142 120,142 94,242 202,100 138,100 176,14" fill="${grad("#FFF08A", "#FFB800")}" ${L}/>` +
				`<polygon points="150,30 86,124 106,124 140,50" fill="#FFFFFF" opacity="0.5"/>`
			);
		},
		// the Prism crack: a crystal cluster
		IconCrack() {
			const big = grad("#C9F6FF", "#7B5CFF");
			const side = grad("#9FE9FF", "#5A4BFF");
			return (
				`<polygon points="62,96 92,128 86,214 44,214 36,128" fill="${side}" ${L}/>` +
				`<polygon points="196,110 222,138 216,214 178,214 172,138" fill="${side}" ${L}/>` +
				`<polygon points="128,18 172,72 162,222 94,222 84,72" fill="${big}" ${L}/>` +
				`<polygon points="128,18 128,222 94,222 84,72" fill="#FFFFFF" opacity="0.35"/>` +
				`<rect x="20" y="212" width="216" height="24" rx="12" fill="#6B6292" ${L}/>`
			);
		},
		// Twist "Big Ones": a big friendly elephant head
		TwistBigOnes() {
			const grey = grad("#D7DCF0", "#9AA3C7");
			return (
				`<ellipse cx="56" cy="116" rx="46" ry="60" fill="${grey}" ${L}/>` +
				`<ellipse cx="200" cy="116" rx="46" ry="60" fill="${grey}" ${L}/>` +
				`<ellipse cx="60" cy="118" rx="26" ry="38" fill="#FFB3C7"/>` +
				`<ellipse cx="196" cy="118" rx="26" ry="38" fill="#FFB3C7"/>` +
				`<circle cx="128" cy="116" r="72" fill="${grey}" ${L}/>` +
				`<path d="M114 160 C112 200 126 226 156 228 C172 228 176 214 164 212 C146 214 142 196 144 160 Z" fill="${grey}" ${L}/>` +
				`<circle cx="102" cy="110" r="11" fill="${INK}"/><circle cx="154" cy="110" r="11" fill="${INK}"/>` +
				`<circle cx="106" cy="106" r="4" fill="#FFFFFF"/><circle cx="158" cy="106" r="4" fill="#FFFFFF"/>` +
				shine(92, 58, 44, 14, 7)
			);
		},
		// Twist "Zoomies": a sneaker with speed lines
		TwistZoomies() {
			return (
				`<rect x="10" y="104" width="54" height="16" rx="8" fill="#FFFFFF" ${L}/>` +
				`<rect x="22" y="138" width="44" height="16" rx="8" fill="#FFFFFF" ${L}/>` +
				`<rect x="10" y="172" width="54" height="16" rx="8" fill="#FFFFFF" ${L}/>` +
				`<path d="M88 70 H150 L162 130 C206 136 234 154 234 184 V196 H80 V120 Z" fill="${grad("#FF8FA3", "#E83A5A")}" ${L}/>` +
				`<rect x="74" y="190" width="166" height="30" rx="14" fill="#F3F5F9" ${L}/>` +
				`<path d="M112 100 L146 100 M116 122 L152 122" stroke="#FFFFFF" stroke-width="9" stroke-linecap="round"/>` +
				shine(96, 78, 46, 10, 5)
			);
		},
		// Twist "Popcorn": a striped bucket
		TwistPopcorn() {
			const puff = (x, y, r) => `<circle cx="${x}" cy="${y}" r="${r}" fill="#FFF6E3" ${L}/>`;
			return (
				puff(80, 102, 30) + puff(176, 102, 30) + puff(128, 84, 34) + puff(104, 118, 28) + puff(152, 118, 28) +
				`<clipPath id="pb"><polygon points="60,118 196,118 178,240 78,240"/></clipPath>` +
				`<polygon points="60,118 196,118 178,240 78,240" fill="#FFFFFF"/>` +
				`<g clip-path="url(#pb)"><rect x="60" y="110" width="26" height="140" fill="#FF4257"/><rect x="112" y="110" width="26" height="140" fill="#FF4257"/><rect x="164" y="110" width="26" height="140" fill="#FF4257"/></g>` +
				`<polygon points="60,118 196,118 178,240 78,240" fill="none" ${L}/>` +
				`<rect x="52" y="112" width="152" height="20" rx="8" fill="#FF6B7A" ${L}/>`
			);
		},
		// cosmetic category: outfits (a shirt on a hanger; the chestplate is the Armor slot)
		CatOutfit() {
			return (
				`<path d="M128 44 C128 22 156 22 156 40" fill="none" stroke="${INK}" stroke-width="14" stroke-linecap="round"/>` +
				`<path d="M128 44 C128 22 156 22 156 40" fill="none" stroke="#C8CCDA" stroke-width="6" stroke-linecap="round"/>` +
				`<path d="M60 64 L104 48 Q128 72 152 48 L196 64 L232 112 L198 132 L190 116 V228 H66 V116 L58 132 L24 112 Z" fill="${grad("#FF9FD0", "#E8459B")}" ${L}/>` +
				`<path d="M104 48 Q128 86 152 48" fill="none" ${L}/>` +
				star(128, 160, 30, "#FFFFFF", `opacity="0.9"`) +
				shine(72, 76, 16, 70, 8)
			);
		},
		// cosmetic category: emotes (a happy face)
		CatEmote() {
			return (
				`<circle cx="128" cy="128" r="100" fill="${grad("#FFE680", "#FFB800")}" ${L}/>` +
				`<path d="M84 104 Q96 88 108 104" fill="none" stroke="${INK}" stroke-width="10" stroke-linecap="round"/>` +
				`<path d="M148 104 Q160 88 172 104" fill="none" stroke="${INK}" stroke-width="10" stroke-linecap="round"/>` +
				`<path d="M78 138 Q128 206 178 138 Z" fill="${INK}"/><path d="M98 160 Q128 186 158 160 Z" fill="#FF6B7A"/>` +
				`<ellipse cx="66" cy="148" rx="16" ry="10" fill="#FF8AA0" opacity="0.7"/><ellipse cx="190" cy="148" rx="16" ry="10" fill="#FF8AA0" opacity="0.7"/>` +
				shine(74, 44, 60, 16, 8)
			);
		},
		// cosmetic category: nameplates
		CatNameplate() {
			return (
				`<rect x="18" y="66" width="220" height="124" rx="26" fill="${grad("#FFB3E6", "#FF5FA8")}" ${L}/>` +
				`<rect x="36" y="84" width="184" height="88" rx="16" fill="#FFFFFF" opacity="0.25"/>` +
				`<rect x="56" y="104" width="144" height="18" rx="9" fill="#FFFFFF"/>` +
				`<rect x="56" y="136" width="96" height="16" rx="8" fill="#FFFFFF" opacity="0.8"/>` +
				star(196, 76, 26, "#FFE680", L)
			);
		},
		// cosmetic category: portrait frames
		CatFrame() {
			return (
				`<rect x="26" y="26" width="204" height="204" rx="18" fill="${grad("#FFE680", "#D98A0B")}" ${L}/>` +
				`<rect x="58" y="58" width="140" height="140" rx="8" fill="${grad("#9FE9FF", "#3D8BFF")}" ${L}/>` +
				`<circle cx="160" cy="98" r="18" fill="#FFF08A"/>` +
				`<path d="M62 196 L104 132 L132 168 L152 146 L194 196 Z" fill="#3BE37A"/>` +
				`<rect x="58" y="58" width="140" height="140" rx="8" fill="none" ${L}/>` +
				shine(40, 36, 120, 10, 5)
			);
		},
		// sparkle (Lumi, equip, glow): a big four-point star and a small one
		IconSparkle() {
			const s4 = (cx, cy, r, w) => `M${cx} ${cy - r} Q${cx + w} ${cy - w} ${cx + r} ${cy} Q${cx + w} ${cy + w} ${cx} ${cy + r} Q${cx - w} ${cy + w} ${cx - r} ${cy} Q${cx - w} ${cy - w} ${cx} ${cy - r} Z`;
			return (
				`<path d="${s4(112, 140, 100, 16)}" fill="${grad("#FFFBE0", "#FFD23F")}" ${L}/>` +
				`<path d="${s4(196, 58, 46, 8)}" fill="#FFF6C8" ${L}/>`
			);
		},
		// hero portrait fallback: a bust with a star (the helmet is the Helmet slot)
		IconHero() {
			return (
				`<path d="M34 240 C34 158 222 158 222 240 Z" fill="${grad("#7FDDFF", "#2E9BE6")}" ${L}/>` +
				`<circle cx="128" cy="92" r="56" fill="${grad("#9BE8FF", "#4FB8F0")}" ${L}/>` +
				star(128, 206, 24, "#FFFFFF") +
				shine(98, 52, 34, 14, 7)
			);
		},
		// tutorial "tap here": a touch ripple (a lone finger can read as a rude gesture; the glove
		// is the Gloves slot)
		IconHand() {
			const ring = (r, w, o) =>
				`<circle cx="128" cy="128" r="${r}" fill="none" stroke="${INK}" stroke-width="${w + 14}" opacity="${o}"/>` +
				`<circle cx="128" cy="128" r="${r}" fill="none" stroke="#FFFFFF" stroke-width="${w}" opacity="${o}"/>`;
			return (
				ring(104, 12, 0.55) +
				ring(70, 16, 0.85) +
				`<circle cx="128" cy="128" r="36" fill="${grad("#FFFFFF", "#D9DDEA")}" ${L}/>` +
				shine(110, 104, 22, 10, 5)
			);
		},
		// Equip Best: a chestplate with a green "up" badge (the plain arrow is quick-chat "Go")
		IconEquipBest() {
			return (
				`<path d="M58 44 L100 30 Q128 56 156 30 L198 44 L222 106 L190 118 L186 214 H70 L66 118 L34 106 Z" fill="${grad("#EEF1F7", "#9AA3C7")}" ${L}/>` +
				`<path d="M128 70 V200" stroke="#AEB3D6" stroke-width="8"/>` +
				`<circle cx="184" cy="190" r="48" fill="${grad("#7DF0A6", "#24B35A")}" ${L}/>` +
				`<polygon points="184,156 212,192 196,192 196,220 172,220 172,192 156,192" fill="#FFFFFF" ${L}/>`
			);
		},
		// Founder pass: a golden ticket (the plain star is quick-chat "Nice")
		IconFounder() {
			return (
				`<mask id="tk"><rect width="256" height="256" fill="#FFFFFF"/><circle cx="18" cy="128" r="24" fill="#000000"/><circle cx="238" cy="128" r="24" fill="#000000"/></mask>` +
				`<g mask="url(#tk)"><rect x="18" y="62" width="220" height="132" rx="18" fill="${grad("#FFE680", "#F2A20C")}" ${L}/></g>` +
				`<circle cx="18" cy="128" r="24" fill="none" ${L}/><circle cx="238" cy="128" r="24" fill="none" ${L}/>` +
				`<rect x="56" y="82" width="144" height="92" rx="10" fill="none" stroke="#FFFFFF" stroke-width="6" stroke-dasharray="12 9" opacity="0.8"/>` +
				star(128, 128, 36, "#FFFFFF", L)
			);
		},
		// quick-chat "Thanks": thumbs up (the heart is Health)
		ChatThanks() {
			const skin = grad("#FFE08A", "#FFB830");
			// a big thumb rising from the top-left of the fist, sleeve on the right
			return (
				`<rect x="52" y="14" width="62" height="140" rx="31" fill="${skin}" ${L}/>` +
				`<rect x="44" y="108" width="146" height="124" rx="30" fill="${skin}" ${L}/>` +
				`<rect x="59" y="96" width="48" height="30" fill="${skin}"/>` +
				`<path d="M52 128 V45 C52 6 114 6 114 45 V112" fill="none" ${L}/>` +
				`<path d="M124 140 H176 M124 170 H178 M124 200 H172" stroke="#D98A0B" stroke-width="9" stroke-linecap="round"/>` +
				`<rect x="184" y="104" width="56" height="132" rx="12" fill="#3D8BFF" ${L}/>` +
				shine(66, 26, 14, 60, 7)
			);
		},
		// 2nd / 3rd place medals on ribbons (1st is the trophy, the rosette is the Badge category)
		IconMedal2() {
			return medal("#EEF1F7", "#9AA3C7", "2");
		},
		IconMedal3() {
			return medal("#F2B27A", "#B8642A", "3");
		},
		// --- skills: drawn white/grey, recolored to Player Cyan by recolor_pack ---
		// Brann AnvilDrop: a falling anvil (the plain anvil is the Forge)
		SkillAnvil() {
			return (
				`<polygon points="128,168 146,198 188,190 162,216 204,240 52,240 94,216 68,190 110,198" fill="#C8CCDA" ${L}/>` +
				`<rect x="58" y="8" width="16" height="46" rx="8" fill="#C8CCDA" ${L}/><rect x="120" y="0" width="16" height="40" rx="8" fill="#C8CCDA" ${L}/><rect x="182" y="8" width="16" height="46" rx="8" fill="#C8CCDA" ${L}/>` +
				`<path d="M28 66 H216 V98 H172 L162 132 H190 V160 H66 V132 H94 L84 98 H62 C44 98 32 86 28 66 Z" fill="#FFFFFF" ${L}/>`
			);
		},
		// Brann SpinningStorm: a tornado (the swirl orb is the Portal)
		SkillStorm() {
			const band = (x, y, w) => `<rect x="${x}" y="${y}" width="${w}" height="34" rx="17" fill="#FFFFFF" ${L}/>`;
			return (
				band(116, 196, 46) + band(96, 160, 84) + band(70, 122, 128) + band(48, 84, 164) + band(24, 40, 208) +
				`<path d="M60 58 H170 M90 100 H200 M100 138 H170" stroke="#C8CCDA" stroke-width="8" stroke-linecap="round"/>`
			);
		},
		// Vela Constellation: three linked stars (the single star is quick-chat "Nice")
		SkillStars() {
			return (
				`<path d="M64 176 L132 72 L200 160" fill="none" stroke="${INK}" stroke-width="22" stroke-linecap="round"/>` +
				`<path d="M64 176 L132 72 L200 160" fill="none" stroke="#C8CCDA" stroke-width="10" stroke-linecap="round"/>` +
				star(64, 176, 50, "#FFFFFF", L) + star(132, 72, 58, "#FFFFFF", L) + star(200, 160, 44, "#FFFFFF", L)
			);
		},
		// Mox MagnetMine: a horseshoe magnet
		SkillMine() {
			const u = "M76 40 V132 A52 52 0 0 0 180 132 V40";
			return (
				`<path d="${u}" fill="none" stroke="${INK}" stroke-width="70"/>` +
				`<path d="${u}" fill="none" stroke="#FFFFFF" stroke-width="56"/>` +
				`<rect x="44" y="18" width="64" height="48" rx="8" fill="#C8CCDA" ${L}/><rect x="148" y="18" width="64" height="48" rx="8" fill="#C8CCDA" ${L}/>` +
				`<path d="M28 100 L8 92 M28 128 L4 132 M228 100 L248 92 M228 128 L252 132" stroke="#C8CCDA" stroke-width="9" stroke-linecap="round"/>`
			);
		},
		SkillRain() {
			const arrow = (x, y) =>
				`<g transform="translate(${x} ${y}) rotate(35)">` +
				`<rect x="-8" y="-70" width="16" height="104" rx="6" fill="#FFFFFF" ${L}/>` +
				`<polygon points="-24,30 24,30 0,70" fill="#FFFFFF" ${L}/>` +
				`<polygon points="-8,-70 -24,-92 -8,-84 0,-96 8,-84 24,-92 8,-70" fill="#C8CCDA" ${L}/></g>`;
			return arrow(70, 120) + arrow(140, 96) + arrow(196, 150);
		},
		SkillGizmo() {
			return (
				`<line x1="128" y1="62" x2="128" y2="28" ${L} stroke-width="12"/><circle cx="128" cy="26" r="16" fill="#FFFFFF" ${L}/>` +
				`<rect x="22" y="104" width="26" height="60" rx="10" fill="#C8CCDA" ${L}/><rect x="208" y="104" width="26" height="60" rx="10" fill="#C8CCDA" ${L}/>` +
				`<rect x="44" y="62" width="168" height="150" rx="40" fill="#FFFFFF" ${L}/>` +
				`<rect x="70" y="96" width="116" height="62" rx="24" fill="#C8CCDA" ${L}/>` +
				`<circle cx="102" cy="127" r="13" fill="${INK}"/><circle cx="154" cy="127" r="13" fill="${INK}"/>` +
				`<rect x="98" y="176" width="60" height="12" rx="6" fill="#C8CCDA" ${L}/>`
			);
		},
		SkillTurret() {
			return (
				`<rect x="120" y="70" width="112" height="36" rx="12" fill="#C8CCDA" ${L} transform="rotate(-20 128 128)"/>` +
				`<path d="M62 150 C62 92 194 92 194 150 Z" fill="#FFFFFF" ${L}/>` +
				`<polygon points="54,150 202,150 222,218 34,218" fill="#C8CCDA" ${L}/>` +
				`<rect x="24" y="206" width="208" height="26" rx="12" fill="#FFFFFF" ${L}/>` +
				`<circle cx="128" cy="124" r="14" fill="${INK}"/>`
			);
		},
		SkillHop() {
			return (
				`<path d="M36 206 C52 52 196 40 212 160" fill="none" stroke="${INK}" stroke-width="44" stroke-linecap="round"/>` +
				`<path d="M36 206 C52 52 196 40 212 160" fill="none" stroke="#FFFFFF" stroke-width="28" stroke-linecap="round"/>` +
				`<polygon points="176,150 248,150 214,214" fill="#FFFFFF" ${L}/>` +
				`<rect x="14" y="222" width="70" height="18" rx="9" fill="#C8CCDA" ${L}/>`
			);
		},
	};

	function atlas() {
		const names = Object.keys(icons);
		let body = "";
		names.forEach((name, i) => {
			body += `<g transform="translate(${i * 256} 0)">${icons[name]()}</g>`;
		});
		const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${names.length * 256}" height="256" viewBox="0 0 ${names.length * 256} 256"><defs>${defs.join("")}</defs>${body}</svg>`;
		return { names, svg, width: names.length * 256, height: 256 };
	}
	return { atlas };
})();
