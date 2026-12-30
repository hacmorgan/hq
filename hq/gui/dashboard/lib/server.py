#!/usr/bin/env python3


"""
Backend API for dashboard
"""


import json
import os
import yaml
from fastapi import FastAPI
import uvicorn
from fastapi.responses import FileResponse

from fastapi.middleware.cors import CORSMiddleware
from typing import TypeAlias
from pathlib import Path
from pydantic import BaseModel
from hq.sysbs import find_hq
from hq.emily import relationship_time, why_is_emily_great


app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],  # Allows all methods
    allow_headers=["*"],  # Allows all headers
)


Response: TypeAlias = dict[str, str]


HQ = find_hq()
HQ_RECIPES = HQ / "etc/kopi/recipes"

# Where the UI keeps its state (the recipe selection and how each recipe was last
# scaled), outside the repo. Read on every request so it can be changed per run.
DEFAULT_STATE_FILE = Path.home() / ".local/state/hq-dashboard/state.json"


def state_file() -> Path:
    return Path(os.environ.get("DASHBOARD_STATE_FILE", DEFAULT_STATE_FILE))


@app.get("/")
def read_root() -> Response:
    """
    Get root of API
    """
    return {"message": "Welcome to My Web App API"}


@app.get("/recipes/{filename}")
def get_recipe(filename: str) -> dict:
    """
    Get a specific recipe by path/name

    Recipes are stored as YAML (see ``etc/kopi/RECIPE_FORMAT.md``). This parses the
    YAML and returns it as structured JSON for the UI to render and scale, alongside
    the raw text so the UI can offer raw editing.

    Args:
        filename: The name of the recipe file, which is the path of the recipe relative
            to hq's recipes directory, with path separators replaced by ".."s (e.g.
            "pourover..clever")

    Returns:
        A dictionary with:
            name: the recipe's relative path
            raw: the raw file contents (for the editor)
            recipe: the parsed YAML mapping, or None if it could not be parsed
            parse_error: present only when the YAML could not be parsed into a mapping
        or an error message if the recipe file is not found.
    """
    # Reconstruct the path to the recipe file from the request
    filename = filename.replace("..", "/")
    file_path = HQ_RECIPES / filename

    # Return an error message if the file does not exist
    if not file_path.exists():
        return {"error": f"Recipe not found: {file_path}"}

    raw = file_path.read_text(encoding="utf-8")
    result: dict = {"name": filename, "raw": raw, "recipe": None}
    try:
        parsed = yaml.safe_load(raw)
    except yaml.YAMLError as exc:
        result["parse_error"] = str(exc)
        return result

    if isinstance(parsed, dict):
        result["recipe"] = parsed
    elif parsed is not None:
        result["parse_error"] = "Recipe YAML is not a mapping"
    return result


class RecipeUpdate(BaseModel):
    content: str


@app.put("/recipes/{filename}")
def update_recipe(filename: str, update: RecipeUpdate) -> Response:
    """
    Update a recipe's content

    Args:
        filename: The name of the recipe file (same encoding as GET)
        update: New content for the recipe
    """
    filename = filename.replace("..", "/")
    file_path = HQ_RECIPES / filename

    if file_path.exists():
        file_path.write_text(update.content, encoding="utf-8")
        return {"success": f"Recipe updated: {filename}"}

    return {"error": f"Recipe not found: {file_path}"}


@app.get("/recipes")
def list_recipes() -> list[Path]:
    """
    Get all recipes in alphabetical order

    Returns:
        Names of all recipes in hq's recipe directory, sorted alphabetically
    """
    return sorted(
        "/".join(path.relative_to(HQ_RECIPES).parts)
        for path in HQ_RECIPES.rglob("*")
        if not path.is_dir()
    )


def _resolve_use(token, parsed: dict, by_base: dict, exclude: str):
    """Resolve a `uses:` entry (a recipe path or filename) to a recipe path.

    Returns the path, or None if it can't be resolved unambiguously.
    """
    t = str(token).strip()
    if t in parsed and t != exclude:  # already a full path
        return t
    base = t.split("/")[-1].replace(" ", "-")  # filename, or a spaced name
    cands = [c for c in by_base.get(base, []) if c != exclude]
    return cands[0] if len(cands) == 1 else None


def _scopes(data: dict):
    """Every mapping in a recipe that can carry `ingredients` directly.

    That is the recipe itself, its components, each variant, and each variant's
    own components — so callers don't have to know where a recipe happens to
    keep a given ingredient.
    """

    def components_of(node: dict):
        for comp in node.get("components") or []:
            if isinstance(comp, dict):
                yield comp

    yield data
    yield from components_of(data)
    for variant in data.get("variants") or []:
        if isinstance(variant, dict):
            yield variant
            yield from components_of(variant)


def _ingredient_items(data: dict) -> list[str]:
    """All ingredient item names, across every scope, lowercased."""
    out: list[str] = []
    for scope in _scopes(data):
        for ing in scope.get("ingredients") or []:
            if isinstance(ing, dict) and ing.get("item"):
                out.append(str(ing["item"]).strip().lower())
            elif isinstance(ing, str):
                out.append(ing.strip().lower())
    return out


def _has_basis(data: dict) -> bool:
    return any(
        isinstance(i, dict) and i.get("basis") is True
        for scope in _scopes(data)
        for i in scope.get("ingredients") or []
    )


@app.get("/recipe-index")
def recipe_index() -> list[dict]:
    """
    Lightweight metadata for every recipe, in one call, for the dashboard's
    grouped/searchable list and graph views.

    Each entry has:
        path: recipe path relative to the recipes dir (e.g. "meat/portugese-chicken")
        category: the top-level directory (e.g. "meat"), or "" for root recipes
        name: display name (the recipe's `name`, else the prettified filename)
        hasBasis: whether the recipe has a scaling basis ingredient
        ingredients: sorted unique ingredient item names (lowercased)
        uses: resolved paths of recipes this one explicitly `uses:` (sub-recipes)
    """
    files = sorted(p for p in HQ_RECIPES.rglob("*") if not p.is_dir())
    rels = ["/".join(p.relative_to(HQ_RECIPES).parts) for p in files]

    parsed: dict[str, dict] = {}
    for path, rel in zip(files, rels):
        try:
            data = yaml.safe_load(path.read_text(encoding="utf-8"))
        except yaml.YAMLError:
            data = None
        parsed[rel] = data if isinstance(data, dict) else {}

    # filename -> path(s), for resolving `uses:` entries written as bare names
    by_base: dict[str, list[str]] = {}
    for rel in rels:
        by_base.setdefault(rel.split("/")[-1], []).append(rel)

    index: list[dict] = []
    for rel in rels:
        data = parsed[rel]
        uses_raw = data.get("uses") or []
        if isinstance(uses_raw, str):
            uses_raw = [uses_raw]
        uses: list[str] = []
        for token in uses_raw:
            resolved = _resolve_use(token, parsed, by_base, rel)
            if resolved and resolved not in uses:
                uses.append(resolved)
        index.append(
            {
                "path": rel,
                "category": rel.split("/")[0] if "/" in rel else "",
                "name": (data.get("name") or rel.split("/")[-1].replace("-", " ")),
                "hasBasis": _has_basis(data),
                "ingredients": sorted(set(_ingredient_items(data))),
                "uses": uses,
            }
        )
    return index


@app.get("/state")
def get_state() -> dict:
    """
    Get the UI's saved state: a JSON object, empty if nothing has been saved (or
    the file is unreadable)
    """
    try:
        state = json.loads(state_file().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return state if isinstance(state, dict) else {}


@app.put("/state")
def put_state(state: dict) -> Response:
    """
    Replace the UI's saved state with the given JSON object

    Written to a temporary file and renamed over the old one, so a reader never sees
    half a file.
    """
    path = state_file()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(state), encoding="utf-8")
    tmp.replace(path)
    return {"success": "ok"}


@app.get("/relationship_time")
def get_relationship_time() -> Response:
    """
    Compute how long Emily and Hamish have been dating
    """
    relationship_time_string = relationship_time(return_timedelta=False)
    return {"time": relationship_time_string}


@app.get("/why_emily_is_great")
def get_why_emily_is_great() -> Response:
    """
    Get a list of reasons why Emily is great
    """
    return {"reason": why_is_emily_great()}


if __name__ == "__main__":
    # All interfaces by default, so a fresh machine serves on whatever LAN address it
    # gets. The UI finds the API on the host it was loaded from, port 10498.
    uvicorn.run(app, host=os.environ.get("DASHBOARD_HOST", "0.0.0.0"), port=10498)
