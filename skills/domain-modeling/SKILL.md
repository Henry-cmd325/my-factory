---
name: domain-modeling
description: Turn plain-language requirements into C# domain classes whose guards enforce every business rule. Use before writing any slice, and whenever a requirement adds or changes a rule.
---

# Domain modeling

The C# domain classes are the documentation of the system. There is no separate spec. A reader must be able to learn every business rule by reading the domain project, so every rule lives there as code, and nowhere else.

## Rules

1. **One rule, one guard.** Each business rule from the request becomes a guard inside the aggregate or value object that owns it. Write the rule in one plain-English `<summary>` line above the guard's member, in the user's words (for example `/// Stock on hand can never go negative.`).
2. **Aggregates protect themselves.** State changes only through methods with business names (`Receive`, `Issue`). No public setters, no public constructors that skip the guards. Use static factories: `Create(...)` for new objects and `Restore(...)` for loading from storage. `Restore` checks the same invariants as `Create`.
3. **Value objects for constrained values.** If a value has a format or a range (a SKU, a quantity), make it a `readonly record struct` with a `Parse` or `From` factory that throws on bad input. A value object never exists in an invalid state. Aggregate methods take value objects, not raw `int` or `string` (`Issue(Quantity quantity)`), so callers must validate input before they load anything.
4. **Fail with domain exceptions, with useful messages.** The message is part of the API (it becomes the ProblemDetails `detail`): name the rule and the rejected value, and test it. Invalid operations throw a type derived from `DomainException`. Leave the object unchanged when a guard fails. Pick the type with one question: *could the same call succeed on this same object later, after its state changes?* "This same object" is the one that **holds the rule** (the stock item that has a maximum), not something the request creates (a receipt, an adjustment). Only state that changes counts; what is fixed when the object is created (an order's lines) does not. Decide by the cause, never by the slice: the same limit can be broken for either reason.
   - No (the input itself is wrong: a negative quantity, a malformed SKU, a SKU that is not on this order): a plain `DomainException`, which the API answers with 400. Check these before the state rules, so the answer does not depend on the state (inventory run 3: a SKU not on a closed order is still 400).
   - Yes (the input is fine, the current state forbids it: not enough stock, order already closed): a specific subtype named after the rule (`InsufficientStockException`), which the API answers with 409.
   - Worked example (inventory run 5): stock on hand has a maximum. A quantity that is too large *on its own* can never succeed, so the value object rejects it (`Quantity.From`, 400). Stock already on hand *plus* the quantity passing the maximum can succeed later, after units leave, so it is `OnHandLimitExceededException` (409), for receipts and adjustments alike. Run 1 had answered 400 for receipts and run 5 answered 409 for adjustments: one limit, two answers, until the cause decided.
   - A request that names something that does not exist in its **body** (not its route) is never 404: 400 if it can never become valid, 409 if it can (run 5: a write-off for a SKU never stored has nothing on hand yet, so 409; found units create the SKU).
5. **Two aggregates in one operation.** By default the handler calls each aggregate's method, the one named in the route first (see `vertical-slice`). When one aggregate's rule decides what happens to the other (an adjustment's reason decides whether units leave or arrive), the deciding aggregate may call an `internal` method of the other inside the domain project, guards first and its own state change last, so a failed guard leaves both unchanged (inventory run 5, `StockAdjustment.Apply` and `StockItem.Adjust`).
6. **Many aggregates in one operation (interim).** One transaction across many aggregates only when the business needs all-or-nothing, with a documented maximum per request; the deciding aggregate checks every other one before it changes any. See [Many aggregates in one operation](#many-aggregates-in-one-operation-interim) (inventory run 6).
7. **Pure and deterministic.** The domain project references only the BCL. No ASP.NET, no database driver, no logging. Pass time and IDs in as arguments; never call `DateTime.Now`, `Guid.NewGuid()` or `Random` inside the domain.
8. **Guard arithmetic.** Check for overflow before adding or multiplying counters. Put explicit upper limits on inputs that come from users.
9. **AOT-safe.** No reflection. Use `[GeneratedRegex]` for patterns.
10. **Persistence details stay out.** Concurrency tokens, row versions and table names belong to the store, not the domain class.

## Many aggregates in one operation (interim)

> **Interim rule.** It holds until the factory decides how DDD works with model-driven engineering; that review may replace it.

Classic DDD changes one aggregate per transaction and lets the others follow later (eventual consistency, sagas). In a factory project there is one service and one database, so:

- **One transaction across many aggregates is allowed only when the business needs all-or-nothing.** "An order reserves every line or none" qualifies; "update a report later" does not.
- **The deciding aggregate checks every other aggregate before it changes any.** The other aggregate exposes an `internal Check<Operation>` that throws exactly what the change would throw and changes nothing; its public method calls the same check, so no rule is written twice. Then the deciding aggregate applies every change. A failed check leaves every aggregate unchanged.
- **A documented maximum per request.** The deciding aggregate states how many others one request may touch, as a guard (plain `DomainException`, 400) and in its `<summary>`. This bounds the transaction and the locks.
- The store loads them in one batch query and locks them in a fixed order (see `vertical-slice`, data access).
- **Sagas only across service boundaries.** Never split one service's all-or-nothing rule into a saga.

Worked example (inventory run 6, sales orders). A sales order has 1 to 50 lines (the maximum), each a different SKU. `SalesOrder.Place`, `Ship` and `Cancel` take the stock items of the order's SKUs:

```csharp
/// <summary>Checks every line, then changes every line: a failed check leaves every stock item unchanged.</summary>
private void ForEachLine(IReadOnlyDictionary<Sku, StockItem> stock, Action<StockItem, Quantity> check, Action<StockItem, Quantity> change)
{
    var items = lines.Select(l => (Item: ItemOf(stock, l.Sku), l.Quantity)).ToList();
    items.ForEach(i => check(i.Item, i.Quantity));
    items.ForEach(i => change(i.Item, i.Quantity));
}

public void Ship(IReadOnlyDictionary<Sku, StockItem> stock)
{
    EnsureOpen("ship");                                  // the order's own rule first
    ForEachLine(stock, (item, q) => item.CheckShip(q), (item, q) => item.Ship(q));
    Status = SalesOrderStatus.Shipped;
}
```

`StockItem.Reserve` became `CheckReserve(quantity); Reserved += quantity;`, so the public method and the order share one guard. The line rules (count, duplicate SKU) are checked before any stock rule, so they are 400 whatever is stored.

## When a requirement changes an existing rule

Requirements change old rules (inventory run 2: "issue at most what is on hand" became "issue at most what is available"). Then:

1. Change the guard and its `<summary>` line so the code states only the new rule. Do not keep the old rule alive behind a flag.
2. Name the change in the commit body: the old rule, the new rule, and the requirement that changed it.
3. Change the properties that encode the old rule, following `property-testing` ("Changing a property"). This is the only reason an existing property may change.
4. If the requirement does not say clearly that the old rule changes, keep the old rule and ask.

## Layout

```
src/<App>.Domain/
  DomainException.cs
  <Area>/
    <Aggregate>.cs
    <ValueObject>.cs
    <SpecificException>.cs
```

`<Area>` is a business area (`Stock`, `Orders`), never a technical layer.

## Checks that prove it

- Every guard has at least one property in `<App>.Domain.Tests` (see the `property-testing` skill).
- An architecture test fails if `<App>.Domain` references any assembly outside the BCL.
- The mutation score of `<App>.Domain` is reported on every run (see the `mutation-testing` skill). A surviving mutant in a guard means a rule is not really tested.

## Never

- Business rules in endpoints, handlers or SQL only. (A database constraint may repeat a rule as defense in depth, but the domain guard is the source of truth.)
- Anemic classes with public setters plus a "validator" somewhere else.
- `Service` or `Manager` classes in the domain.
