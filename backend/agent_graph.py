"""LangGraph implementation of the bounded research loop."""
from collections.abc import Callable
from typing import Literal, TypedDict


class ResearchState(TypedDict):
    round: int
    done: bool


def run_turns(turn: Callable[[int], bool], max_rounds: int) -> None:
    from langgraph.graph import END, START, StateGraph

    if max_rounds <= 0:
        return

    def plan_and_execute(state: ResearchState) -> ResearchState:
        current = state["round"] + 1
        return {"round": current, "done": turn(current)}

    def next_node(state: ResearchState) -> Literal["research", "finish"]:
        return "finish" if state["done"] or state["round"] >= max_rounds else "research"

    graph = StateGraph(ResearchState)
    graph.add_node("research", plan_and_execute)
    graph.add_edge(START, "research")
    graph.add_conditional_edges("research", next_node, {"research": "research", "finish": END})
    graph.compile().invoke({"round": 0, "done": False},
                           config={"recursion_limit": max_rounds + 2})
