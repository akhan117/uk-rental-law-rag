const { test } = require("node:test");
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { setImmediate } = require("node:timers/promises");
const { JSDOM } = require("jsdom");

const html = readFileSync(require.resolve("./index.html"), "utf8");
const script = readFileSync(require.resolve("./app.js"), "utf8");
const provenance = { law_as_of: "2026-10-08", legal_notice: "Legal information, not legal advice." };
const source = {
  chunk_id: "section-11",
  citation: "Landlord and Tenant Act 1985, s.11",
  url: "https://example.test/section/11",
  text: "Keep in repair the structure and exterior of the dwelling-house.",
};

function frame(event, data) {
  return "event: " + event + "\n" + "data: " + JSON.stringify(data) + "\n\n";
}

async function ask(t, backend) {
  const { window } = new JSDOM(html, { runScripts: "outside-only" });
  t.after(() => window.close());
  window.TextDecoder = TextDecoder;
  window.HTMLElement.prototype.scrollIntoView = () => {};
  window.fetch = async (url) => url === "/health" ? Response.json({
    corpus: { acts: 7, cases: 0 }, law_as_of: provenance.law_as_of, hosted: true,
  }) : backend;
  window.eval(script);
  const doc = window.document;
  doc.getElementById("question").value = "What must my landlord repair?";
  doc.getElementById("ask-form").dispatchEvent(new window.Event("submit", { cancelable: true }));
  await setImmediate();
  assert.equal(doc.querySelector("#ask-form button").disabled, false);
  return doc;
}

test("renders an answer, source, and attached quote from a streamed response", async (t) => {
  const claim = "The landlord must maintain the structure.";
  const doc = await ask(t, new Response(frame("sources", { sources: [source] }) + frame("answer", {
    ...provenance, abstained: false, short_answer: claim, applicable_law: source.citation,
    how_it_applies: "This can include the roof.", uncertainties: "",
    sources: [source], claim_evidence: [{ claim, chunk_id: source.chunk_id, quote: source.text }],
    meta: { latency_ms: 1400, model: "fixture", llm_calls: 1, tokens_in: 40, tokens_out: 28 },
  })));
  assert.equal(doc.querySelector(".short-answer-text").textContent, claim);
  assert.equal(doc.querySelector(".applicable-law-text").textContent, source.citation);
  assert.match(doc.querySelector(".how-applies-text").textContent, /roof/);
  assert.equal(doc.querySelector(".sources-block a").href, source.url);
  assert.equal(doc.querySelector(".claim-evidence-list .source-text").textContent, source.text);
  assert.match(doc.querySelector(".answer-provenance").textContent, /Law as of 2026-10-08.*not legal advice/);
  assert.match(doc.querySelector(".answer .answer-meta:last-child").textContent, /1\.4s.*68 tokens/);
  assert.equal(doc.querySelector(".sources-preview"), null);
});

test("renders an abstention with the repeal note, source and snapshot date", async (t) => {
  const doc = await ask(t, new Response(frame("answer", {
    ...provenance, abstained: true, short_answer: "Insufficient evidence.", scope_note: "Low confidence.",
    uncertainties: "Section 21 is no longer in force in this snapshot.", sources: [source],
  })));
  assert.equal(doc.querySelector(".abstain-text").textContent, "Insufficient evidence.");
  assert.equal(doc.querySelector(".abstain-reason").textContent, "Low confidence.");
  assert.match(doc.querySelector(".abstain-uncertainties").textContent, /Section 21/);
  assert.equal(doc.querySelector(".near-misses").hidden, false);
  assert.match(doc.querySelector(".answer-provenance").textContent, /2026-10-08/);
});

test("renders a provider error event and enables retry", async (t) => {
  const doc = await ask(t, new Response(frame("error", { detail: "Provider unavailable" })));
  assert.match(doc.querySelector(".loading.error").textContent, /Provider unavailable/);
  assert.equal(doc.querySelector(".answer"), null);
});

test("renders a connection error if the stream ends without an answer", async (t) => {
  const doc = await ask(t, new Response(""));
  assert.match(doc.querySelector(".loading.error").textContent, /closed before an answer/);
});
