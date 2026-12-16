#!/usr/bin/env node
// Serve a durable Pi host over ducknng until SIGINT/SIGTERM.
// Prints {"url":"...","pid":...} on stdout once the endpoint is listening.
import { readFile } from "node:fs/promises";
import { parseArgs } from "node:util";
import type { Message } from "@earendil-works/pi-ai";
import { createModels, type Provider } from "@earendil-works/pi-ai/models";
import { fauxAssistantMessage, fauxProvider, type FauxResponseFactory } from "@earendil-works/pi-ai/providers/faux";
import { section } from "@earendil-works/pi-durable";
import { openDurableEndpoint, type DurableEndpointOptions } from "./host/ducknng-endpoint.ts";
import { createPiAuth } from "./host/pi-auth.ts";
import { createParkedRTool, jsonSchemaToPiSchema, ParkedJobQueue, R_TOOL_RESULT_SIGNAL } from "./host/r-tools.ts";

const usage = `Usage: node src/cli.ts [--db <path>] [--listen <url>] [--locator <path>]
                      [--model <provider/id>] [--extension <path>] [--pi-bin <path>]
                      [--tools-json <path>] [--sections-json <path>] [--faux]`;

function parseModel(value: string | undefined) {
	if (value === undefined) return undefined;
	const slash = value.indexOf("/");
	if (slash <= 0 || slash === value.length - 1) throw new Error(`--model must be <provider/id>, got "${value}"`);
	return { provider: value.slice(0, slash), modelId: value.slice(slash + 1) };
}

function text(message: Message | undefined): string {
	if (!message || message.role !== "user") return "";
	if (typeof message.content === "string") return message.content;
	return message.content.flatMap((block) => block.type === "text" ? [block.text] : []).join("\n");
}

/** Offline provider that echoes the latest user prompt, forever. */
function faux(model: { provider: string; modelId: string } | undefined): Provider {
	const handle = fauxProvider({ provider: model?.provider ?? "faux", models: [{ id: model?.modelId ?? "faux" }] });
	const echo: FauxResponseFactory = (context) => {
		handle.appendResponses([echo]);
		return fauxAssistantMessage(`faux: ${text(context.messages.at(-1))}`);
	};
	handle.setResponses([echo]);
	return handle.provider;
}

/** Built-in providers whose credentials are resolved by `pi auth`. */
async function piProviders(piBin?: string) {
	const { builtinProviders } = await import("@earendil-works/pi-ai/providers/all");
	const auth = createPiAuth({ piBin, minExpiry: "5m" });
	const models = createModels();
	for (const provider of builtinProviders()) {
		models.setProvider(Object.create(provider, { auth: { value: auth.getProviderAuth(provider.id) } }) as Provider);
	}
	return models;
}

async function main() {
	const { values } = parseArgs({
		options: {
			db: { type: "string" },
			listen: { type: "string" },
			locator: { type: "string" },
			model: { type: "string" },
			extension: { type: "string" },
			"pi-bin": { type: "string" },
			"tools-json": { type: "string" },
			"sections-json": { type: "string" },
			faux: { type: "boolean", default: false },
			help: { type: "boolean", short: "h", default: false },
		},
		strict: true,
	});
	if (values.help) {
		process.stdout.write(`${usage}\n`);
		return;
	}
	const model = parseModel(values.model);
	const options: DurableEndpointOptions = {
		path: values.db,
		listen: values.listen,
		locator: values.locator,
		extensionPath: values.extension,
	};
	if (values["tools-json"]) {
		const rawTools = JSON.parse(await readFile(values["tools-json"], "utf8")) as Array<{
			name: string;
			description: string;
			params?: unknown;
			replay?: "safe" | "unsafe";
		}>;
		const parkedJobs = new ParkedJobQueue();
		options.tools = rawTools.map((spec) =>
			createParkedRTool({
				name: spec.name,
				description: spec.description,
				parameters: jsonSchemaToPiSchema(spec.params),
				replay: spec.replay === "unsafe" ? "unsafe" : "safe",
				onJob: (job) => parkedJobs.push(job),
			}).tool,
		);
		options.signals = [R_TOOL_RESULT_SIGNAL];
		options.parkedJobs = parkedJobs;
	}
	if (values["sections-json"]) {
		const rawSections = JSON.parse(await readFile(values["sections-json"], "utf8")) as Array<{
			key: string;
			text: string;
		}>;
		options.sections = rawSections.map((spec) => section(spec.key, () => spec.text));
	}
	if (values.faux) {
		options.provider = faux(model);
	} else {
		options.models = await piProviders(values["pi-bin"]);
		if (model) {
			if (!options.models.getProvider(model.provider)) throw new Error(`Unknown provider: ${model.provider}`);
			options.model = model;
		}
	}

	const endpoint = await openDurableEndpoint(options);
	let stopping: Promise<void> | undefined;
	const stop = (signal: NodeJS.Signals) => stopping ??= endpoint.close().then(
		() => process.exit(0),
		(error: unknown) => {
			process.stderr.write(`piknit-durable: error during ${signal} shutdown: ${error instanceof Error ? error.message : String(error)}\n`);
			process.exit(1);
		},
	);
	process.on("SIGINT", stop);
	process.on("SIGTERM", stop);
	process.stdout.write(`${JSON.stringify({ url: endpoint.url, pid: process.pid })}\n`);
}

main().catch((error: unknown) => {
	process.stderr.write(`piknit-durable: ${error instanceof Error ? error.message : String(error)}\n`);
	if (String((error as { code?: unknown })?.code).startsWith("ERR_PARSE_ARGS")) process.stderr.write(`${usage}\n`);
	process.exitCode = 1;
});
