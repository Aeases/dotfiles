// The window side of rdmenu (~/.local/bin/rdmenu): lists every waiting rdmenu
// call and hands each answer back through a file.
//
// Laid out like the bluetooth extension's Devices: a list of the waiting
// prompts (arrow keys to move between them), each one's description in the
// panel beside it, a tag saying whether it has a draft. Enter opens it: a
// message box, or for a call with items, a dmenu-style list. With just one
// waiting, it opens straight away.
//
// Unlike `vicinae dmenu`, this is an ordinary extension view, so hiding the
// window (Super+W) leaves it where it is, and Escape only goes back to the
// list (or out of it): the calls keep waiting, and "Resumable Prompt" in
// vicinae's search brings them back. Only the Cancel action cancels. What's
// typed is kept as a draft under the request's key, so a cancelled prompt
// asked again starts from it.
//
// Files (in $XDG_RUNTIME_DIR/rdmenu):
//   <id>.req.json    { id, pid, created, key, title, description, placeholder, items, multiline, initial }
//   <id>.res.json    written here: { ok, text }
//   view.alive       touched while this view is up, so rdmenu knows not to relaunch it
// Drafts: ~/.cache/rdmenu/drafts/<key>

import {
	Action,
	ActionPanel,
	Color,
	Form,
	Icon,
	Keyboard,
	List,
	closeMainWindow,
	popToRoot,
	useNavigation,
} from "@vicinae/api";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { useEffect, useRef, useState } from "react";

type Request = {
	id: string;
	pid: number;
	created?: number;
	key: string;
	title: string;
	description: string;
	placeholder: string;
	items: string[];
	multiline: boolean;
	initial: string;
};

const DIR = path.join(process.env.XDG_RUNTIME_DIR ?? os.tmpdir(), "rdmenu");
const DRAFTS = path.join(process.env.XDG_CACHE_HOME ?? path.join(os.homedir(), ".cache"), "rdmenu", "drafts");
const ALIVE = path.join(DIR, "view.alive");
const CANCEL_KEY: Keyboard.Shortcut = { modifiers: ["ctrl", "shift"], key: "backspace" };

// Answered here already (rdmenu removes the answer once it has read it).
const answered = new Set<string>();

function waiting(req: Request): boolean {
	if (answered.has(req.id)) return false;
	try {
		process.kill(req.pid, 0);
		return !fs.existsSync(path.join(DIR, `${req.id}.res.json`));
	} catch {
		return false;
	}
}

// Every request whose caller is still waiting, oldest first.
function readRequests(): Request[] {
	let names: string[] = [];
	try {
		names = fs.readdirSync(DIR).filter((n) => n.endsWith(".req.json"));
	} catch {
		return [];
	}
	const reqs: Request[] = [];
	for (const name of names) {
		try {
			const req: Request = JSON.parse(fs.readFileSync(path.join(DIR, name), "utf8"));
			if (waiting(req)) reqs.push(req);
		} catch {}
	}
	return reqs.sort((a, b) => (a.created ?? 0) - (b.created ?? 0));
}

function answer(req: Request, ok: boolean, text: string) {
	const file = path.join(DIR, `${req.id}.res.json`);
	if (answered.has(req.id) || fs.existsSync(file) || !fs.existsSync(path.join(DIR, `${req.id}.req.json`))) return;
	answered.add(req.id);
	fs.writeFileSync(`${file}.tmp`, JSON.stringify({ ok, text }));
	fs.renameSync(`${file}.tmp`, file);
}

const draftFile = (req: Request) => path.join(DRAFTS, req.key.replace(/[^A-Za-z0-9_.-]/g, "_"));

function loadDraft(req: Request): string {
	try {
		return fs.readFileSync(draftFile(req), "utf8");
	} catch {
		return "";
	}
}

function saveDraft(req: Request, text: string) {
	try {
		fs.mkdirSync(DRAFTS, { recursive: true });
		if (text) fs.writeFileSync(draftFile(req), text);
		else fs.rmSync(draftFile(req), { force: true });
	} catch {}
}

function touchAlive() {
	try {
		fs.mkdirSync(DIR, { recursive: true });
		fs.writeFileSync(ALIVE, String(Date.now()));
	} catch {}
}

// After one's answered: back to the list, or away once none are left.
async function finish(pop: () => void) {
	if (readRequests().length > 0) {
		pop();
		return;
	}
	await closeMainWindow();
	await popToRoot({ clearSearchBar: true });
}

const firstLine = (s: string) => s.split("\n").find((l) => l.trim())?.trim() ?? "";

function ago(created?: number): string {
	if (!created) return "";
	const s = Math.max(0, Date.now() / 1000 - created);
	if (s < 60) return "just now";
	if (s < 3600) return `${Math.floor(s / 60)}m`;
	return `${Math.floor(s / 3600)}h`;
}

const kind = (req: Request) =>
	req.items.length > 0 ? `Pick one of ${req.items.length}` : req.multiline ? "Text (multi-line)" : "Text (one line)";

// The description as markdown: "• " lines become a list.
function markdown(req: Request, draft: string): string {
	const body = req.description
		.split("\n")
		.map((l) => l.replace(/^\s*•\s*/, "- "))
		.join("\n");
	const parts = [`## ${req.title || "Prompt"}`, body];
	if (draft) parts.push("---", "**Draft**", draft.split("\n").map((l) => `> ${l}`).join("\n"));
	return parts.filter(Boolean).join("\n\n");
}

// --- The list of waiting prompts ---------------------------------------

export default function Prompt() {
	const { push, pop } = useNavigation();
	const [reqs, setReqs] = useState<Request[]>(() => readRequests());
	const [drafts, setDrafts] = useState<Record<string, string>>({});
	const [detail, setDetail] = useState(true);
	const [, setTick] = useState(0);
	const opened = useRef(false);

	useEffect(() => {
		const poll = () => {
			touchAlive();
			const next = readRequests();
			setReqs(next);
			setDrafts(Object.fromEntries(next.map((r) => [r.id, loadDraft(r)])));
			setTick((t) => t + 1);
		};
		poll();
		const timer = setInterval(poll, 500);
		return () => {
			clearInterval(timer);
			try {
				fs.rmSync(ALIVE, { force: true });
			} catch {}
		};
	}, []);

	const open = (req: Request) => push(<Answer req={req} pop={pop} />);

	// Only one waiting when the window opens: straight into it.
	useEffect(() => {
		if (opened.current) return;
		opened.current = true;
		if (reqs.length === 1) open(reqs[0]);
	}, []);

	const cancel = async (req: Request) => {
		answer(req, false, "");
		if (readRequests().length === 0) {
			await closeMainWindow();
			await popToRoot({ clearSearchBar: true });
		}
	};

	return (
		<List
			navigationTitle={reqs.length === 1 ? "1 prompt waiting" : `${reqs.length} prompts waiting`}
			searchBarPlaceholder="Filter waiting prompts…"
			isShowingDetail={detail && reqs.length > 0}
		>
			<List.EmptyView icon={Icon.Tray} title="Nothing waiting" description="rdmenu prompts show up here." />
			<List.Section title="Waiting">
				{reqs.map((req) => {
					const draft = drafts[req.id] ?? "";
					const icon =
						req.items.length > 0 ? Icon.BulletPoints : draft ? Icon.Pencil : Icon.TextCursor;
					return (
						<List.Item
							key={req.id}
							icon={{ source: icon, tintColor: draft ? Color.Yellow : Color.Blue }}
							title={req.title || "Prompt"}
							subtitle={detail ? undefined : firstLine(req.description)}
							keywords={[req.description]}
							// With the panel open the row is narrow: just the draft tag
							// (the rest is in the panel).
							accessories={
								detail
									? draft
										? [{ tag: { value: "Draft", color: Color.Yellow } }]
										: []
									: [
											draft
												? { tag: { value: "Draft", color: Color.Yellow }, icon: Icon.Pencil }
												: { tag: { value: "Empty", color: Color.SecondaryText } },
											{ text: ago(req.created), icon: Icon.Clock },
										]
							}
							detail={
								<List.Item.Detail
									markdown={markdown(req, draft)}
									metadata={
										<List.Item.Detail.Metadata>
											<List.Item.Detail.Metadata.Label title="Kind" text={kind(req)} />
											<List.Item.Detail.Metadata.Label
												title="Draft"
												text={
													draft
														? { value: `${draft.length} characters`, color: Color.Yellow }
														: { value: "None yet", color: Color.SecondaryText }
												}
												icon={Icon.Pencil}
											/>
											{req.created ? (
												<List.Item.Detail.Metadata.Label
													title="Waiting since"
													text={new Date(req.created * 1000).toLocaleTimeString([], {
														hour: "2-digit",
														minute: "2-digit",
													})}
													icon={Icon.Clock}
												/>
											) : null}
										</List.Item.Detail.Metadata>
									}
								/>
							}
							actions={
								<ActionPanel>
									<Action
										title={req.items.length > 0 ? "Choose" : "Write"}
										icon={Icon.Pencil}
										onAction={() => open(req)}
									/>
									{draft && req.items.length === 0 ? (
										<Action
											title="Submit Draft As Is"
											icon={Icon.CheckCircle}
											shortcut={{ modifiers: ["ctrl"], key: "return" }}
											onAction={async () => {
												answer(req, true, draft);
												saveDraft(req, "");
												if (readRequests().length === 0) {
													await closeMainWindow();
													await popToRoot({ clearSearchBar: true });
												}
											}}
										/>
									) : null}
									<Action
										title={detail ? "Hide Details" : "Show Details"}
										icon={Icon.AppWindowSidebarRight}
										shortcut={{ modifiers: ["ctrl"], key: "d" }}
										onAction={() => setDetail((d) => !d)}
									/>
									<Action
										title="Cancel Prompt"
										icon={Icon.XMarkCircle}
										style={Action.Style.Destructive}
										shortcut={CANCEL_KEY}
										onAction={() => cancel(req)}
									/>
								</ActionPanel>
							}
						/>
					);
				})}
			</List.Section>
		</List>
	);
}

// --- Answering one -------------------------------------------------------

function Answer({ req, pop }: { req: Request; pop: () => void }) {
	return req.items.length > 0 ? <Choose req={req} pop={pop} /> : <Write req={req} pop={pop} />;
}

function useStillWaiting(req: Request): boolean {
	const [ok, setOk] = useState(() => waiting(req));
	useEffect(() => {
		const timer = setInterval(() => setOk(waiting(req)), 500);
		return () => clearInterval(timer);
	}, [req.id]);
	return ok;
}

const GONE = "⚠ Nothing's waiting for this any more (the rdmenu call ended).";

function Write({ req, pop }: { req: Request; pop: () => void }) {
	const [text, setText] = useState(() => loadDraft(req) || req.initial);
	const alive = useStillWaiting(req);

	const change = (value: string) => {
		setText(value);
		saveDraft(req, value);
	};

	const submit = async () => {
		answer(req, true, text);
		saveDraft(req, "");
		await finish(pop);
	};

	const cancel = async () => {
		answer(req, false, "");
		await finish(pop);
	};

	const field = {
		id: "text",
		title: req.multiline ? "Message" : "Answer",
		autoFocus: true,
		value: text,
		onChange: change,
		placeholder: req.placeholder,
	};

	return (
		<Form
			navigationTitle={req.title || "Prompt"}
			actions={
				<ActionPanel>
					<Action.SubmitForm title="Submit" icon={Icon.CheckCircle} onSubmit={submit} />
					<Action title="Back to Prompts" icon={Icon.ArrowLeft} shortcut={{ modifiers: ["ctrl"], key: "l" }} onAction={pop} />
					<Action
						title="Cancel Prompt"
						icon={Icon.XMarkCircle}
						style={Action.Style.Destructive}
						shortcut={CANCEL_KEY}
						onAction={cancel}
					/>
				</ActionPanel>
			}
		>
			{!alive ? <Form.Description text={GONE} /> : null}
			{req.description ? <Form.Description title={kind(req)} text={req.description} /> : null}
			{req.description ? <Form.Separator /> : null}
			{req.multiline ? <Form.TextArea {...field} /> : <Form.TextField {...field} />}
		</Form>
	);
}

function Choose({ req, pop }: { req: Request; pop: () => void }) {
	const [text, setText] = useState(() => loadDraft(req) || req.initial);
	const alive = useStillWaiting(req);
	const typed = text.trim();
	const exact = req.items.some((item) => item === typed);
	const about = [alive ? "" : GONE, req.description].filter(Boolean).join("\n\n");

	const change = (value: string) => {
		setText(value);
		saveDraft(req, value);
	};

	const submit = async (value: string) => {
		answer(req, true, value);
		saveDraft(req, "");
		await finish(pop);
	};

	const cancel = async () => {
		answer(req, false, "");
		await finish(pop);
	};

	const actions = (value: string) => (
		<ActionPanel>
			<Action title="Submit" icon={Icon.CheckCircle} onAction={() => submit(value)} />
			<Action
				title="Submit Typed Text"
				icon={Icon.TextCursor}
				shortcut={{ modifiers: ["shift"], key: "return" }}
				onAction={() => submit(text)}
			/>
			<Action title="Back to Prompts" icon={Icon.ArrowLeft} shortcut={{ modifiers: ["ctrl"], key: "l" }} onAction={pop} />
			<Action
				title="Cancel Prompt"
				icon={Icon.XMarkCircle}
				style={Action.Style.Destructive}
				shortcut={CANCEL_KEY}
				onAction={cancel}
			/>
		</ActionPanel>
	);

	const detail = about ? <List.Item.Detail markdown={about} /> : undefined;

	return (
		<List
			searchText={text}
			onSearchTextChange={change}
			searchBarPlaceholder={req.placeholder || "Search…"}
			navigationTitle={req.title || "Prompt"}
			isShowingDetail={!!about}
		>
			{typed && !exact ? (
				<List.Item title={typed} subtitle="what you typed" icon={Icon.TextCursor} detail={detail} actions={actions(typed)} />
			) : null}
			{req.items.map((item, i) => (
				<List.Item key={`${i}:${item}`} title={item} detail={detail} actions={actions(item)} />
			))}
		</List>
	);
}
