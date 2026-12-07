---
name: property-testing
description: Write CsCheck property-based tests that prove every domain rule over random inputs and random sequences of operations. Use whenever a domain guard is added or changed.
---

# Property-based testing

Example tests show that one case works. Properties show that a rule holds for every input the generator can make. Every domain rule gets properties; examples are only for documenting a specific case or replaying a saved failure.

## Tools

- [CsCheck](https://github.com/AnthonyLloyd/CsCheck) with xUnit. Test project: `tests/<App>.Domain.Tests`.
- One test file per aggregate or value object: `<Type>Properties.cs`.
- CsCheck 5 API reminders: `Gen.Int[a, b]`, `Gen.Char["abc"]`, `Gen.String[Gen.Char["xy"], min, max]`, `Gen.OneOf(g1, g2)`, `Gen.Const(x)`, `Gen.Enum<T>()`, `Gen.Select(g1, g2)`, `g.Array[min, max]`. Do not name a field like a domain type (a `Gen<int> Quantity` field hides the `Quantity` type).

## What to write, for each rule

1. **The invariant holds after any sequence.** Generate a random list of operations (valid and invalid), apply it, and check the invariant after every step. Compare against a tiny model (an `int`, a `List`) that is obviously correct. This is the most important property: it finds bugs no one thought of.
2. **A failed operation changes nothing.** When a guard throws, the object is equal to its state before the call.
3. **Valid input is accepted, invalid input is rejected.** Generate both sides of each boundary: just inside, just outside, far outside.
4. **Round trips.** `Parse(x.ToString()) == x`, `Restore(state) == original`, "receive n then issue n" returns to the start.

5. **Error messages name the rejected value.** Assert on the message (or part of it). Without this, mutation testing reports every message as a surviving mutant.

The same model-based idea works one level up: generate random sequences of HTTP requests and compare status codes and bodies with the model (see `vertical-slice`). In inventory run 1 this property found a real bug that the example tests missed.

Generate edge values on purpose: `0`, `1`, `-1`, `int.MaxValue`, empty strings, the longest allowed string and one more.

**A fixed limit gets its exact edge on every run.** A range that merely contains the limit is not enough: `Gen.Int[0, 53]` hits exactly 50 in only about 85% of runs, so in inventory run 6 Stryker let `> MaxLines` mutated to `>= MaxLines` survive in code no one had touched. Add the edge to the generator (`Gen.OneOf(Gen.Int[0, 60], Gen.Int[MaxLines - 1, MaxLines + 1])`) or write an example test for the limit and one past it. A survivor in unchanged code means a property that only sometimes reaches the edge: fix the generator, do not re-run until it passes.

### Edges that depend on the state

In a sequence, the edges that matter move: "exactly what is available" is 7 now and 3 after the next issue. A random number almost never lands on them. Generate a **pick** instead of a number, and turn it into a number from the model when the step runs:

```csharp
private enum Pick { Random, Available, OneMoreThanAvailable, Reserved, OneMoreThanReserved }

private static int Resolve(Pick pick, int random, StockModel model) => pick switch
{
    Pick.Available => model.OnHand - model.Reserved,
    Pick.OneMoreThanAvailable => model.OnHand - model.Reserved + 1,
    Pick.Reserved => model.Reserved,
    Pick.OneMoreThanReserved => model.Reserved + 1,
    _ => random,
};
```

Give every state-dependent limit of the aggregate an exact pick and a one-more pick, in domain and HTTP properties. Inventory run 5 planted "releasing exactly everything reserved fails": an HTTP property with random quantities caught it in 2 of 10 runs, the same property with picks in 6 of 10.

```csharp
[Fact]
public void On_hand_never_goes_negative_and_matches_the_model() =>
    Gen.Select(Gen.Bool, Gen.Int[-5, 50]).Array[0, 60].Sample(ops =>
    {
        var item = StockItem.Create(Sku.Parse("SKU-1"));
        var model = 0;
        foreach (var (receive, qty) in ops)
        {
            if (receive && qty > 0) { item.Receive(qty); model += qty; }
            else if (!receive && qty > 0 && qty <= model) { item.Issue(qty); model -= qty; }
            else Assert.ThrowsAny<DomainException>(() => { if (receive) item.Receive(qty); else item.Issue(qty); });
            Assert.True(item.OnHand >= 0);
            Assert.Equal(model, item.OnHand);
        }
    });
```

## Failures and seeds

- When a property fails, CsCheck prints the shrunk input and a seed. Fix the code using the shrunk input.
- Keep the failure: add the seed to the same property (`.Sample(..., seed: "<seed>")`) in a separate `[Fact]` named `Regression_<short description>`. Saved seeds run in every tier.

## Reference models for HTTP properties

A model-based HTTP property compares the API with a *reference model*: a tiny, obviously correct imitation of what the API must answer. It is not the domain model.

- **One reference model per aggregate**, in `tests/<App>.Api.Tests/Models/<Aggregate>Model.cs`, shared by every HTTP property that touches that aggregate. Each rule then lives in exactly one place, whichever area's endpoints it shows up in.
- A command method returns the status code the API must answer and applies the change only when that is a success: `public HttpStatusCode Issue(int quantity)`. Check in the API's order: bad input (400), missing resource (404), state rules (409).
- **A model never calls the domain project.** If it reused `StockItem`, a domain bug would be in both sides and the property would agree with itself. Keep models far simpler than the domain: numbers, flags and status codes only, no error messages (the domain properties check those).
- When one aggregate's operation changes another (a stock count freezes its stock item; a purchase order receipt puts units on hand), the model takes the other model in its constructor and calls it: `new StockCountModel(stockModel)`. Check the aggregate named in the route first, then the other one, and change both or neither, like the store's transaction.
- When a response gains a field (see `vertical-slice`, "Evolving a response"), the aggregate's model gains the value, and the property asserts it with the rest of the body. Old fields keep their assertions.
- A property is then a thin driver: generate requests, send each one, ask the models for the expected status, assert the status and the bodies the models expect.

Inventory run 4 needed this: cycle counts (a new area) changed how the Stock endpoints answer, so the Counting property had to repeat the Stock rules, and the Stock property became silently incomplete. With models per aggregate, the freeze rule is one line in `StockModel` and every property sees it.

## Growing a model-based property

Each aggregate has one model-based domain property and one reference model, and each API area has one model-based HTTP property. When a new operation (or a new slice) joins the aggregate or area, **extend that property**: add the operation to the generator and to the model, and keep every existing assertion. When a requirement changes how an aggregate answers, change its reference model once; every HTTP property that uses it follows. Adding operations adds coverage, so it is not a change to an existing rule. Do not start a second model-based property for the same aggregate or area (inventory run 2 did, because the old one was read-only; the two then drift apart).

## Changing a property

A property may change only when a requirement changes the rule it encodes (see `domain-modeling`, "When a requirement changes an existing rule"). Then:

1. Change only the properties that encode the old rule. Keep the property's name if the rule keeps its meaning; rename it if the rule changes meaning.
2. Make the change in its own commit, `test(<area>)!: <rule> now <new rule>`, with the old and new rule in the body.
3. List every changed property in the pull request, old assertion and new assertion side by side, so the human approves the change of the rule, not just the code.
4. Saved regression seeds still run. If one no longer applies, say why in the same commit.

## Rules for the agent

- **Existing properties are read-only**, except as described in "Growing" and "Changing" above. Never weaken, delete or skip a property to make it pass. If you believe a property is wrong for any other reason, stop and report it.
- A property must fail when the rule is removed. Check this with mutation testing (see `mutation-testing`), not by hand.
- Keep the default iteration count in the agent loop (fast). Bigger runs (`iter:` or `CsCheck_Iter` env var) belong to the nightly tier.
