// Pi 的底栏：换掉自带的那几行。写什么由 footer.py 决定，这里只管画，另外报告还没提问时选的是哪个模型。
import { spawn, type ChildProcess } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";

type Piece = [text: string, color: string | null, bold: boolean];
type Size = { width: number; rows: Piece[][] };

const FOOTER = path.join(path.dirname(fs.realpathSync(fileURLToPath(import.meta.url))), "..", "footer.py");

const STATE = path.join(process.env.XDG_STATE_HOME || path.join(os.homedir(), ".local", "state"), "rex-agent-dash");

function python(): string {
	try {
		return JSON.parse(fs.readFileSync(path.join(STATE, "settings.json"), "utf8")).python || "python3";
	} catch {
		return "python3";
	}
}

function paint([text, color, bold]: Piece): string {
	if (!color && !bold) return text;
	const rgb = color ? `\x1b[38;2;${[1, 3, 5].map((i) => Number.parseInt(color.slice(i, i + 2), 16)).join(";")}m` : "";
	return `${bold ? "\x1b[1m" : ""}${rgb}${text}${color ? "\x1b[39m" : ""}${bold ? "\x1b[22m" : ""}`;
}

export default function (pi: any) {
	let child: ChildProcess | undefined;
	let later: ReturnType<typeof setTimeout> | undefined;
	const stop = () => {
		clearTimeout(later);
		child?.kill();
		child = undefined;
	};

	// 第一次回复之后 Pi 才写会话记录，在那之前选了什么模型，只有它自己知道
	const report = (_event: any, ctx: any) => {
		try {
			const sid = ctx.sessionManager.getSessionId(), file = ctx.sessionManager.getSessionFile();
			if (!ctx.hasUI || !ctx.model || !sid || (file && fs.existsSync(file))) return;
			const { provider, id, name, contextWindow, reasoning, thinkingLevelMap } = ctx.model;
			const to = path.join(STATE, "usage", `pi-${sid}.model.json`), part = `${to}.${process.pid}`;
			fs.mkdirSync(path.dirname(to), { recursive: true });
			fs.writeFileSync(part, JSON.stringify({ provider, model: id, name, contextWindow, reasoning, thinkingLevelMap, effort: pi.getThinkingLevel() }));
			fs.renameSync(part, to);
		} catch {} // 写不成就照设置里的默认模型显示
	};
	for (const name of ["session_start", "model_select", "thinking_level_select"]) pi.on(name, report);

	// 启动、/reload、新建或恢复会话都会触发
	pi.on("session_start", (_event: any, ctx: any) => {
		stop();
		if (!ctx.hasUI) return;
		let view: { show: boolean; sizes?: Size[] } = { show: false };
		let redraw = () => {};
		let rest = "";
		child = spawn(python(), ["-I", FOOTER, "watch", "pi", ctx.sessionManager.getSessionId() || "-", ctx.cwd], {
			stdio: ["ignore", "pipe", "ignore"],
		});
		child.on("error", () => {});
		child.stdout?.setEncoding("utf8").on("data", (text: string) => {
			const lines = (rest + text).split("\n");
			rest = lines.pop() ?? "";
			if (!lines.length) return;
			view = JSON.parse(lines[lines.length - 1]);
			redraw();
		});
		const footer = (tui: any) => {
			redraw = () => tui.requestRender();
			return {
				invalidate() {},
				dispose() {},
				render(width: number): string[] {
					const size = view.show ? view.sizes?.find((s) => s.width <= width) : undefined;
					return size ? size.rows.map((row) => row.map(paint).join("")) : [];
				},
			};
		};
		ctx.ui.setFooter(footer);
		later = setTimeout(() => ctx.ui.setFooter(footer), 500); // 别的扩展也改底栏时，以最后改的为准
	});
	pi.on("session_shutdown", stop);
}
