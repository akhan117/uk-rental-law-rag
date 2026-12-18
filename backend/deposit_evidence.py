"""Direct evidence for a deposit deduction based solely on wear and tear."""
from __future__ import annotations

import re

from schemas import ClaimEvidence, QueryResponse, Source
from tools import Corpus


_QUESTION = re.compile(
    r"(?:can|could|may|is) (?:my|the|a) landlord (?:legally )?(?:allowed to )?"
    r"(?:keep|withhold|retain|deduct from|take money from) "
    r"(?:(?:some|part|all) of )?(?:my|the|a) (?:tenancy |security )?deposit "
    r"for (?:(?:normal|fair|ordinary) )?wear[- ]and[- ]tear\??",
    re.IGNORECASE,
)
_CHUNK_ID = (
    "housing-act-2004:schedule-10-crossheading-"
    "custodial-schemes-termination-of-tenancies-absent-or-uncooperative-landlord-or-tenant"
)
_CITATION = "Housing Act 2004, Schedule 10, para. 4A(5)"
_QUOTE = "other than damage caused by fair wear and tear."


def is_wear_and_tear_question(question: str) -> bool:
    return _QUESTION.fullmatch(" ".join(question.split())) is not None


def deposit_deduction_answer(corpus: Corpus, where: dict | None) -> QueryResponse | None:
    chunk = corpus.by_id.get(_CHUNK_ID)
    if not chunk or any(chunk.get(key) != value for key, value in (where or {}).items()):
        return None

    # The current corpus flattens the paragraph markers into the text. Check
    # the operative words and their scope before making the narrow statement.
    scope = "The provision made by a custodial scheme for the purposes of paragraph 4(1)"
    deduction = (
        "The amount claimed must be referable to—aan amount of unpaid rent or any other "
        "sum due under the terms of the tenancy; orba liability of the tenant to the landlord "
        "arising under or in connection with the tenancy in respect of—idamage to the premises "
        "subject to the tenancy, oriiloss of or damage to property on those premises,"
    )
    text = " ".join(chunk["text"].split())
    if scope not in text or deduction + _QUOTE not in text:
        return None

    short = "Fair wear and tear is excluded from damage claims under this custodial deposit procedure."
    law = f'{_CITATION} excludes damage claims for fair wear and tear.'
    application = "If this procedure applies, the landlord cannot claim for damage caused by fair wear and tear."
    return QueryResponse(
        abstained=False,
        short_answer=short,
        applicable_law=law,
        how_it_applies=application,
        uncertainties="I don't know whether this custodial procedure applies to your deposit "
                      "or whether the condition of the property is due to ordinary wear.",
        sources=[Source(chunk_id=_CHUNK_ID, citation=_CITATION, source_type=chunk["source_type"],
                        url=chunk["url"], text=chunk["text"])],
        citations=[_CITATION],
        claim_evidence=[
            ClaimEvidence(claim=claim, chunk_id=_CHUNK_ID, quote=_QUOTE)
            for claim in (short, law, application)
        ],
    )
