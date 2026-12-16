import { BACKGROUND_CONTEXT } from "@earendil-works/chord/context";
import { LiveDoc, type ConversationId, type LiveState } from "@earendil-works/pi-durable";
import type { DurableHost, SubmitParams, WaitParams } from "./durable-host.ts";

export type LiveTextObservation = {
	/** Emit whatever of `reply` the throttled partials did not show yet. */
	flush(reply: string): void;
	detach(): void;
};

function partialText(live: Readonly<LiveState>): string | undefined {
	const content = live.generation?.message?.content;
	if (!content) return undefined;
	return content.flatMap((block) => block.type === "text" ? [block.text] : []).join("\n");
}

/**
 * Follow `pi.live` of one conversation and call `onDelta` with each new piece of assistant text as the partial answer
 * is committed. Each generation streams from scratch; a generation whose text does not extend the last one (a retry,
 * or the answer after a tool round) is emitted from its start.
 */
export async function observeLiveText(
	host: DurableHost,
	conversationId: number,
	onDelta: (text: string) => void,
): Promise<LiveTextObservation> {
	let shown = "";
	const emit = (text: string) => {
		const delta = text.startsWith(shown) ? text.slice(shown.length) : text;
		shown = text;
		if (delta) onDelta(delta);
	};
	const observation = await host.harness.observeDoc(LiveDoc, conversationId as ConversationId, {
		advance(call) {
			if (call.kind !== "value") return;
			const text = partialText(call.value);
			if (text !== undefined) emit(text);
			else if (call.value.generation) shown = "";
		},
		end() {},
	}, BACKGROUND_CONTEXT);
	if (!observation) throw new Error(`Conversation ${conversationId} has no live document`);
	return { flush: emit, detach: () => observation.detach() };
}

/** Submit one turn, stream its assistant text to `onDelta` while it runs, and resolve with the settled `wait()` result. */
export async function streamDurableTurn(
	host: DurableHost,
	params: SubmitParams & Pick<WaitParams, "timeoutMs">,
	onDelta: (text: string) => void,
) {
	const { timeoutMs, ...submit } = params;
	const conversationId = submit.conversationId ?? (await host.harness.root(BACKGROUND_CONTEXT)).id;
	const live = await observeLiveText(host, conversationId, onDelta);
	try {
		const submitted = await host.submit({ ...submit, conversationId });
		const settled = await host.wait({ conversationId, submissionId: submitted.submissionId, timeoutMs });
		live.flush(settled.reply ?? "");
		return settled;
	} finally {
		live.detach();
	}
}
