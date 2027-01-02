"""Builds assets/foods/foods.bin, the food databases ONT+ carries with it.

Input are the CSVs the converters of github.com/simonoppowa/OpenNutriTracker-Backend
write (scripts/fdc/fdc_to_ont_csv.py and scripts/bls/bls_to_ont_csv.py):

    python3 tool/foods/build_foods.py out/fdc out/bls assets/foods/foods.bin

The rules are those of food_summary and portions_by_food_ids in its sql/schema.sql,
except that the serving is always the first of the sizes, and that there are more of
them. Which foods have a portion there is kept apart: the order of a search and the
meal entry go by it.

Sources: USDA FoodData Central (CC0), Bundeslebensmittelschluessel 4.0, Max
Rubner-Institut (CC BY 4.0). Names are unchanged; amounts are rounded to four digits.
"""
import csv, gzip, json, os, re, sys

NUTRIENTS = 24
UNUSABLE = re.compile(r"\bNFS\b|\bNS as to\b|\byields\b|^Guideline amount", re.I)


def rows(folder, name):
    path = os.path.join(folder, name + ".csv")
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))


def number(text):
    if text in (None, ""):
        return None
    value = float("%.4g" % float(text))
    return int(value) if value == int(value) else value


def main(*args):
    *folders, out = args
    sources, categories, foods = [], [], []
    for folder in folders:
        units = {r["id"]: r["name"] for r in rows(folder, "measure_unit")}
        groups = {r["id"]: r["description"] for r in rows(folder, "food_category")}
        german = {
            r["food_id"]: r["description"]
            for r in rows(folder, "food_translation")
            if r["locale"] == "de" and r["source"] == "native"
        }
        amounts = {}
        for r in rows(folder, "food_nutrient"):
            value = number(r["amount"])
            nutrient = int(r["nutrient_id"])
            if value is None or not 1 <= nutrient <= NUTRIENTS:
                continue
            kept = amounts.setdefault(r["food_id"], [None] * NUTRIENTS)
            old = kept[nutrient - 1]
            kept[nutrient - 1] = value if old is None else max(old, value)
        portions = {}
        for r in rows(folder, "food_portion"):
            portions.setdefault(r["food_id"], []).append(r)
        for food in rows(folder, "food"):
            own = sorted(
                portions.get(food["id"], []),
                key=lambda p: (p["seq_num"] == "", int(p["seq_num"] or 0), int(p["id"])),
            )
            # A size by name, each once. Not every source describes it in words of
            # its own: then it is the amount and the unit, "1 cup, sliced".
            sizes, described = {}, False
            for p in own:
                text, weight = p["portion_description"], number(p["gram_weight"])
                if text:
                    usable = text != "Quantity not specified" and not UNUSABLE.search(text)
                else:
                    unit = units.get(p["measure_unit_id"])
                    words = [p["modifier"]] if unit == "undetermined" else [unit, p["modifier"]]
                    text = " ".join(filter(None, [str(number(p["amount"]) or 1), *words]))
                    usable = any(words) and not UNUSABLE.search(text)
                if usable and (weight or 0) > 0:
                    sizes.setdefault(text, weight)
                    described = described or bool(p["portion_description"])
            serving = None
            if sizes:
                # What is shown first is what is counted: some foods begin with
                # "Quantity not specified", at another weight than any size.
                name, weight = next(iter(sizes.items()))
                serving = [None, "portion", name, weight]
            elif own:
                unit = units.get(own[0]["measure_unit_id"])
                serving = [
                    number(own[0]["amount"]),
                    "portion" if unit == "undetermined" else unit,
                    None,
                    number(own[0]["gram_weight"]),
                ]
            group = groups.get(food["food_category_id"])
            for names, name in ((sources, food["source"]), (categories, group)):
                if name is not None and name not in names:
                    names.append(name)
            foods.append(
                [
                    int(food["id"]),
                    sources.index(food["source"]),
                    food["source_code"],
                    food["description"],
                    food["short_title"] or food["description"],
                    None if group is None else categories.index(group),
                    german.get(food["id"]),
                    serving,
                    [[name, weight] for name, weight in sizes.items()],
                    amounts.get(food["id"], [None] * NUTRIENTS),
                    int(described),
                ]
            )
    foods.sort()
    assert len({f[0] for f in foods}) == len(foods)
    text = json.dumps(
        {"sources": sources, "categories": categories, "foods": foods},
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode()
    with open(out, "wb") as f:
        f.write(gzip.compress(text, 9, mtime=0))
    print(len(foods), "foods,", len(text), "bytes,", os.path.getsize(out), "packed")


if __name__ == "__main__":
    main(*sys.argv[1:])
