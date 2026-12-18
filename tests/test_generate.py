"""Answer generation: schema, prompt bounds, and guarantees that hold whatever
the provider does with the schema."""
from __future__ import annotations

import json
from pathlib import Path

from conftest import ANSWER, CHUNKS, json_reply

import generate


def _hits():
    return [dict(c, distance=0.2) for c in CHUNKS[:3]]


def test_answer_schema_constrains_citations_to_retrieved():
    schema = generate.answer_schema(["Housing Act 1988, s.13(2)", "", "Housing Act 1988, s.13(2)"])
    assert schema["properties"]["citations"]["items"] == {
        "type": "string", "enum": ["Housing Act 1988, s.13(2)"]}
    assert "citations" in schema["required"]
    assert "citations" not in generate.answer_schema([])["properties"]


def test_prompt_labels_part_title_and_lists_allowed_citations():
    prompt = generate.build_user_prompt("q?", None, _hits())
    assert "[Housing Act 1988, Sch.2 Ground 8 - Grounds on which Court must order possession]" in prompt
    assert "The ONLY citations you may use" in prompt


def test_long_excerpts_are_trimmed():
    hit = dict(CHUNKS[0], text="Heading\n\n" + "word. " * 1000, distance=0.1)
    prompt = generate.build_user_prompt("q?", None, [hit])
    assert "[... excerpt truncated ...]" in prompt
    assert len(prompt) < 3000


def test_unretrieved_citation_is_dropped_even_without_enum_enforcement(provider):
    # Simulates a provider that accepted the schema but didn't enforce the enum.
    provider(json_reply(dict(ANSWER, citations=["Housing Act 1988, s.13(2)",
                                                "Invented Act 2099, s.1"])))
    out = generate.generate_answer("q?", None, _hits())
    assert out["citations"] == ["Housing Act 1988, s.13(2)"]


def test_blank_answer_becomes_honest_fallback(provider):
    provider(json_reply({"case_name": "Superstrike", "paragraphs": "..."}))
    out = generate.generate_answer("q?", None, _hits())
    assert "did not return a usable answer" in out["short_answer"]
    assert out["citations"] == []


def test_list_valued_field_is_flattened(provider):
    provider(json_reply(dict(ANSWER, applicable_law=["Housing Act 1988, s.13(2)", "two months"])))
    out = generate.generate_answer("q?", None, _hits())
    assert out["applicable_law"] == "Housing Act 1988, s.13(2)\ntwo months"


def test_generation_records_usage(provider):
    from telemetry import Trace
    provider(json_reply(ANSWER, usage=(900, 120)))
    trace = Trace()
    generate.generate_answer("q?", None, _hits(), trace=trace)
    assert (trace.tokens_in, trace.tokens_out) == (900, 120)


def test_claim_evidence_must_match_the_answer_and_the_named_source():
    from generate import verify_claim_evidence

    answer = {"short_answer": "The landlord must keep the roof in repair."}
    claim = answer["short_answer"]
    source = {"chunk_id": "11", "citation": "Act s.11",
              "text": "Keep in repair the structure and exterior, including the roof."}
    link = {"claim": claim, "citation": source["citation"], "quote": "Keep in repair the structure and exterior"}
    links = verify_claim_evidence([link, dict(link, quote="Repair within thirty days."),
                                   dict(link, claim="An unrelated claim."),
                                   dict(link, citation="Act s.12")], answer, [source])
    assert [item.chunk_id for item in links] == ["11"]

def test_adjacent_subsection_cannot_qualify_general_repair_duty(provider):
    # Dev regression from the live q05 answer. The quote belongs to subsection
    # (1B), which explicitly limits subsection (1A), not the general duty.
    path = Path(__file__).resolve().parents[1] / "eval" / "dev_claims.json"
    case = json.loads(path.read_text(encoding="utf-8"))
    claim, evidence = case["bad_claim"], case["source"]
    draft = dict(ANSWER, short_answer=case["supported_rule"], how_it_applies=claim,
                 claim_evidence=[{"claim": claim, "quote": evidence["text"],
                                  "citation": evidence["citation"]}])
    provider(json_reply(draft))
    answer = generate.generate_answer(case["question"], None, [*_hits(), evidence])
    assert answer["short_answer"] == draft["short_answer"]
    assert answer["how_it_applies"] == ""
    assert "did not verify" in answer["uncertainties"]
    assert not answer["claim_evidence"]

    duty = next(chunk for chunk in CHUNKS
                if chunk["chunk_id"] == "landlord-and-tenant-act-1985:section-11-1")
    fake = provider(json_reply(draft))
    answer = generate.generate_answer(case["question"], None, [*_hits(), duty, evidence])
    prompt = fake.requests[0]["messages"][-1]["content"]
    assert duty["citation"] in prompt
    assert evidence["text"] not in prompt
    assert answer["citations"] == []
    assert not answer["claim_evidence"]


def test_conditions_supported_in_full_are_retained():
    from schemas import ClaimEvidence

    rule = "The duty applies only when the condition is met."
    answer = dict.fromkeys(generate.ANSWER_FIELDS, "")
    answer["applicable_law"] = rule
    assert not generate.omit_unverified_conditions(
        answer, [ClaimEvidence(claim=rule, quote=rule, chunk_id="rule")])
    assert answer["applicable_law"] == rule
