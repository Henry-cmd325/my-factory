---
name: vertical-slice
description: Build an HTTP use case as an AOT-safe vertical slice (FastSharp endpoints on Minimal APIs, Clean core). Use when creating, changing or reviewing endpoints, endpoint groups, handlers, stores or Program.cs in a factory project.
---

# Vertical slice

Code is organised by feature. Each use case is one slice folder that holds its endpoint, its handler and its data access. The slices sit on top of a pure domain project (see `domain-modeling`). Endpoints use [FastSharp](https://github.com/Henry-cmd325/FastSharp): the namespace tree is the route tree, and a source generator maps every endpoint at compile time, so there is nothing to register by hand and nothing to scan at runtime.

## Project layout

```
src/
  <App>.Domain/                     # BCL only
  <App>.Api/
    Features/<Area>/
      <Area>Group.cs                # route prefix and conventions of the area
      <SliceName>/
        <SliceName>.cs              # request, response, Map(), Handle()
        <SliceName>.Store.cs        # data access for this slice only
    Infrastructure/                 # cross-cutting only: JSON context, exception handler, DB setup, paging
    Program.cs
tests/
  <App>.Domain.Tests/               # property-based tests of the domain
  <App>.Api.Tests/                  # HTTP tests against a real database in Docker
  <App>.Architecture.Tests/         # dependency rules
db/
  migrations/0001_<name>.sql        # schema, forward-only (see the `docker` skill)
```

`<SliceName>` is verb + noun: `ReceiveStock`, `IssueStock`, `GetOrderById`, `ListOrders`. No `Services`, `Repositories`, `DTOs`, `Mappers` or `Handlers` folders.

## FastSharp setup

- Reference `FastSharp.Modules` with an exact version (it is a beta: `1.0.0-beta.18` or later; beta.17 breaks `WebApplicationFactory` tests). It brings the source generator; do not add `FastSharp.Generators`. Do not reference `FastSharp.Models`: it is retired (see [Paging](#paging)).
- `Program.cs` calls `app.MapFastSharpEndpoints()` once. With no argument it maps the application's own assembly (the API project), also under `WebApplicationFactory`.
- If endpoints ever live in a class library, that library references `FastSharp.Modules`, sets `<EnableRequestDelegateGenerator>true</EnableRequestDelegateGenerator>` (web projects turn it on by default, libraries do not, and Native AOT needs it), and `Program.cs` lists every assembly: `app.MapFastSharpEndpoints(typeof(Program).Assembly, typeof(BillingGroup).Assembly)`.
- FastSharp registers nothing in DI. Call `builder.Services.AddProblemDetails()` yourself.

## Endpoint group (one per area)

```csharp
namespace App.Api.Features.Stock;

public static class StockGroup
{
    public static RouteGroupBuilder Map(IEndpointRouteBuilder parent) =>
        parent.MapGroup("/stock").WithTags("Stock");
}
```

- A group is a static class with exactly `public static RouteGroupBuilder Map(IEndpointRouteBuilder parent)` that returns `parent.MapGroup(...)`. No attribute, no interface: FastSharp finds it by that shape.
- An endpoint maps into the group of its own namespace or the closest one above it. Groups nest the same way. An endpoint with no group above it maps on the app (for example a `/health` endpoint in `App.Api.Health`).
- **One group per namespace.** The namespace decides, not the folder.
- Prefixes and routes start with `/`. A slice's route is relative to its group: `"/"`, `"/{sku}"`, `"/{sku}/issues"`.
- Everything the area's endpoints share (tags, authorization, filters) goes on the group, as plain Minimal API chaining.
- Response types that several slices of the area return (the same order view from create, get and cancel) live in the area's namespace, in `Features/<Area>/<Type>.cs` next to the group, never in a slice's namespace (inventory run 3).

## Slice anatomy (commands)

A slice is a `public sealed class` named like its folder that implements `IEndpoint`.

```csharp
using FastSharp.Modules;

namespace App.Api.Features.Stock.IssueStock;

public sealed record IssueStockRequest(int Quantity);
public sealed record IssueStockResponse(string Sku, int OnHand);

public sealed class IssueStock : IEndpoint
{
    public static void Map(IEndpointRouteBuilder app) =>
        app.MapPost("/{sku}/issues", Handle).WithName(nameof(IssueStock));

    internal static async Task<Results<Ok<IssueStockResponse>, NotFound>> Handle(
        string sku, IssueStockRequest request, IIssueStockStore store, CancellationToken ct)
    {
        var parsed = Sku.Parse(sku);                  // parse every input first:
        var quantity = Quantity.From(request.Quantity); // bad input is 400 whatever is stored
        var loaded = await store.FindAsync(parsed, ct);
        if (loaded is null) return TypedResults.NotFound();
        loaded.Item.Issue(quantity);                  // the domain enforces the rules
        await store.SaveAsync(loaded, ct);
        return TypedResults.Ok(new IssueStockResponse(loaded.Item.Sku.Value, loaded.Item.OnHand));
    }
}
```

- `Map` is static and the endpoint has no instance: every service is a handler parameter.
- The handler only orchestrates: parse, load, call the domain, save, map. **No business rule in the handler.**
- Take route ids as `string` and parse them with the value object (`PurchaseOrderId.Parse(id)`), not with a route constraint like `{id:guid}`: a constraint turns a malformed id into 404 instead of 400.
- A JSON number the request must contain is `int?` in the request record, and the handler answers 400 "<Field> is required." when it is null. A plain `int` turns a missing field into `0`, which is only rejected by accident, and not at all when 0 is valid (inventory run 4: a count of 0 units).
- Parse **every** input into domain value objects before the first store call. Otherwise the answer to bad input depends on what is stored (inventory run 1: an invalid quantity on an unknown SKU answered 404 instead of 400).
- Map request to domain and domain to response by hand, inside the slice. No mapping libraries.
- Return `TypedResults` with a `Results<...>` union so the API shape is visible in the signature.
- Split a slice into `.Contracts.cs`, `.Endpoint.cs`, `.Handler.cs`, `.Store.cs` only when the main file passes ~150 lines or the store has more than two queries.

## Query slices (reads)

A slice that only reads (`GetStock`, `ListOrders`) follows the same anatomy, with these differences:

- **One aggregate by id:** restore the aggregate with `Restore(...)` and map it, so derived values (such as `Available`) come from the domain and are never computed twice. The store needs no row version.
- **Lists and reports:** read straight into the response record with a `SELECT` shaped for the screen. Do not restore aggregates just to throw them away. Values derived by a domain rule are still computed by the domain: call a static domain method or select the stored columns the rule needs.
- Query parameters are parsed like any other input, before the store call. Unknown filter values are 400.
- A missing single resource is 404. An empty list is `200` with an empty array, never 404.
- A list is always paged (see [Paging](#paging)), with an upper limit on the page size.

## Paging

`FastSharp.Models` is retired, so the project owns its paging types, in `Infrastructure/Paging.cs`:

```csharp
public readonly record struct PageRequest(int Page, int Size)
{
    public const int MaxSize = 100;
    public static PageRequest From(int? page, int? size) => /* defaults 1 and 20; 400 for page < 1 or size outside 1..MaxSize */;
    public int Offset => (Page - 1) * Size;
}

public sealed record Page<T>(IReadOnlyList<T> Items, int PageNumber, int PageSize, long TotalCount);
```

- The store uses `LIMIT $n OFFSET $m` and a stable `ORDER BY` that ends with a unique column. `count(*) OVER ()` gives the total in the same query, but returns no row past the last page; then count with a second query.
- `PageRequest.From` and other query-parameter checks throw `DomainException`, so bad values become 400 through the same exception handler.
- Native AOT JSON needs each closed generic type in `AppJsonContext`: `[JsonSerializable(typeof(Page<OrderSummary>))]`.

## Data access

- Each slice owns `I<SliceName>Store` and `<SliceName>Store` in `<SliceName>.Store.cs`. The interface has only what this slice needs. No `IRepository<T>`.
- **The duplication is intended.** Several slices may hold the same `SELECT` to load the same aggregate. When a column is added, update every store that loads that aggregate (find them with a search for the table name) and let the HTTP tests prove each one. Do not extract a shared repository to avoid it; a shared `Restore` call in the domain is enough.
- PostgreSQL with `NpgsqlDataSource` and plain commands: `db.CreateCommand("... WHERE sku = $1")` with typed `NpgsqlParameter<T>`, read with `reader.GetInt32(0)`. No Dapper: even with Dapper.AOT 1.1.0 intercepting every call, Native AOT publish still reports 20+ trimming and AOT warnings from `Dapper.dll` (inventory run 1). Use `NpgsqlSlimDataSourceBuilder`.
- The slim builder leaves optional type mappings off, arrays among them: `WHERE sku = ANY($1)` with an `NpgsqlParameter<string[]>` compiles and publishes clean, then fails on every call (500, inventory run 6). Pass one parameter per value (`WHERE sku IN ($1, $2, ...)`), or call `EnableArrays()` on the builder in `Program.cs` if many slices need arrays. Skip the query for an empty list: `IN ()` is a syntax error, and the domain rejects an empty request itself.
- Writes that can race use optimistic concurrency: the store keeps a `version` column next to the domain object and updates `WHERE version = @expected`. Zero rows changed means a `ConcurrencyConflictException`, which the API turns into 409.
- **A command that changes two aggregates** (a receipt on a purchase order also puts the units on hand) loads both in its one store, calls the guards of the aggregate named in the route first, and saves both in one transaction with a version check on each row (inventory run 3). The first guard that fails decides the 409 the client sees, so the order of the calls is part of the API: test it.
- **A command that changes many aggregates** (interim rule, see `domain-modeling`, "Many aggregates in one operation"): the store loads them in **one batch query**, saves the deciding aggregate and every other row in one transaction with a version check on each, and updates the other rows **in a fixed order** (sorted by key, for example `OrderBy(l => l.Sku.Value, StringComparer.Ordinal)`). Two requests that touch the same rows then lock them in the same order and cannot deadlock. A concurrency test sends requests that name the same keys in different orders (inventory run 6: 30 parallel two-line sales orders, lines in both orders).
- Repeat critical domain rules as database constraints (`CHECK (on_hand >= 0)`) as defense in depth.
- Schema changes go in a new migration file, never in an old one (see the `docker` skill).

## Status codes

One rule for every slice:

| Answer | When | Comes from |
| --- | --- | --- |
| 400 | The request is wrong whatever is stored: bad format, out of range, missing field | Value object `Parse`/`From`, or a plain `DomainException` |
| 404 | The resource in the route does not exist | The handler, after the store returns `null` |
| 409 | The request is well formed, but the current state does not allow it (not enough stock, already closed, version changed) | A `DomainException` subtype per rule, or `ConcurrencyConflictException` |

Ask "could the same request succeed against this same resource later, after its state changes?" Yes means 409, no means 400. The resource is the one that **holds the rule** (the stock item with a maximum), not the record the request creates. Only state that changes counts: a request that names something the resource can never have (a SKU that is not on this order, when lines are fixed at creation) is 400 (inventory run 3). Decide by the cause: a quantity too large on its own is 400, stock on hand plus the quantity passing the maximum is 409 (inventory run 5; see `domain-modeling` for the worked example). 404 is only for the resource in the route; a missing thing named in the body is 400 or 409 by the same question.

### One mapping from errors to status codes

Every exception the API answers with 400 or 409 is listed, by exact type, in one table in `Infrastructure/ProblemMapping.cs`. The `IExceptionHandler` only looks it up; an unlisted type is a 500, never a silent 400.

```csharp
public static class ProblemMapping
{
    public static IReadOnlyDictionary<Type, (int Status, string Title)> ByType { get; } = new Dictionary<Type, (int, string)>
    {
        [typeof(DomainException)] = (StatusCodes.Status400BadRequest, "Business rule broken"),
        [typeof(InsufficientStockException)] = (StatusCodes.Status409Conflict, "Insufficient stock"),
        [typeof(ConcurrencyConflictException)] = (StatusCodes.Status409Conflict, "Concurrent update"),
        // one line per DomainException subtype
    };

    public static (int Status, string Title)? For(Exception exception) =>
        ByType.TryGetValue(exception.GetType(), out var answer) ? answer : null;
}
```

Architecture tests prove it (inventory run 5):

- Every concrete `DomainException` type in the domain assembly (plus `ConcurrencyConflictException`) has an entry.
- Only plain `DomainException` maps to 400; every subtype maps to 409 (a subtype exists to name a state rule).
- No file under `Features/` contains `catch` or builds `BadRequest`, `Conflict`, `Problem`, `ValidationProblem` or `StatusCode` answers.

## Evolving a response

Each run adds features, and a feature sometimes needs to show something new in a response that already exists (inventory run 4: the stock response of a SKU should say that the SKU is being counted). The rule, the same for every slice:

- **Adding a field to an existing response is always allowed.** JSON readers ignore fields they do not know, so old clients keep working. Add it in the same change as the feature; no new route is needed.
- **Removing a field, renaming it, or changing its JSON type (including making it nullable) is a breaking change.** It needs a new version: a new route next to the old one (for example a `V2` group, `/v2/stock/{sku}`), and the old route keeps every field it had until a human retires it. Ask the human before you start a new version; never break the old response to save the work.
- This rule covers responses. Requests are not decided yet: if a feature needs a new request field, make it optional and say so in the pull request.

When a field is added, the tests stay strict:

1. Put the new value in the reference model of the aggregate that owns it (see `property-testing`, "Reference models for HTTP properties"), so the model-based HTTP properties check it on every request.
2. Update every whole-body test. Example tests compare the whole response record (`Assert.Equal(new GetStockResponse(sku, 5, 0, 5, Counting: false), body)`), so a new positional parameter stops them compiling until each expected object has the new value. Give each one the value it really expects. Do **not** give the new parameter a default value to keep old tests compiling, and do not change a whole-body assertion into one that checks only some fields: both let a wrong or missing field slip past.
3. Append the new field to the contract snapshot (below) and update every store that reads into the response (see [Data access](#data-access)).

### Response contract test

An architecture test in `<App>.Architecture.Tests` fails when a response field is removed, renamed or retyped. It compares a committed snapshot, `tests/<App>.Architecture.Tests/Contracts/responses.txt`, one line per field, with the fields `AppJsonContext` serializes today:

```
GetStockResponse.sku: string
GetStockResponse.onHand: number
Page<OrderSummary>.items: OrderSummary[]
```

```csharp
public sealed class ResponseContractTests
{
    private static readonly string[] Recorded = File.ReadAllLines(Path.Combine(AppContext.BaseDirectory, "Contracts", "responses.txt"))
        .Where(line => line.Length > 0 && !line.StartsWith('#')).ToArray();

    [Fact]
    public void No_response_field_is_removed_renamed_or_retyped()
    {
        var current = CurrentFields().ToHashSet();
        var broken = Recorded.Where(line => !current.Contains(line)).ToList();
        Assert.True(broken.Count == 0, "Breaking response changes (need a new version):\n" + string.Join('\n', broken));
    }

    [Fact]
    public void Every_response_field_is_in_the_snapshot()
    {
        var added = CurrentFields().Except(Recorded).ToList();
        Assert.True(added.Count == 0, "Append these lines to Contracts/responses.txt:\n" + string.Join('\n', added));
    }

    // Every type listed in AppJsonContext, except requests. JsonTypeInfo gives the JSON names the API really writes.
    private static IEnumerable<string> CurrentFields() =>
        typeof(AppJsonContext).GetProperties()
            .Where(p => p.PropertyType.IsGenericType && p.PropertyType.GetGenericTypeDefinition() == typeof(JsonTypeInfo<>))
            .Select(p => AppJsonContext.Default.Options.GetTypeInfo(p.PropertyType.GetGenericArguments()[0]))
            .Where(info => info.Kind == JsonTypeInfoKind.Object && !info.Type.Name.EndsWith("Request", StringComparison.Ordinal))
            .SelectMany(info => info.Properties.Select(f =>
                $"{Name(info.Type)}.{f.Name}: {Json(f.PropertyType)}{(f.IsGetNullable && !f.PropertyType.IsValueType ? "?" : "")}"));

    private static string Json(Type t) =>
        Nullable.GetUnderlyingType(t) is { } inner ? Json(inner) + "?"
        : t == typeof(string) || t == typeof(Guid) || t == typeof(DateTime) || t == typeof(DateTimeOffset) || t == typeof(DateOnly) ? "string"
        : t == typeof(bool) ? "boolean"
        : t.IsEnum ? Name(t)
        : t.IsPrimitive || t == typeof(decimal) ? "number"
        : t.IsArray ? Json(t.GetElementType()!) + "[]"
        : t.IsGenericType && t.GetInterfaces().Append(t).Any(i => i.IsGenericType && i.GetGenericTypeDefinition() == typeof(IEnumerable<>)) ? Json(t.GetGenericArguments()[0]) + "[]"
        : Name(t);

    private static string Name(Type t) =>
        t.IsGenericType ? $"{t.Name[..t.Name.IndexOf('`')]}<{string.Join(", ", t.GetGenericArguments().Select(Name))}>" : t.Name;
}
```

- Copy the snapshot to the test output: `<None Include="Contracts/responses.txt" CopyToOutputDirectory="PreserveNewest" />`.
- The tests run on the JIT, so reflection over `AppJsonContext` is fine there; it never reaches the API's Native AOT binary.
- The second test makes every addition visible: the new lines show up in the pull request diff.
- **The snapshot only grows.** A line is removed only when a human retires an old version, in its own commit listed in the pull request. Never edit or delete a line to make the first test pass: that is the breaking change the test exists to catch. The PR tier checks it against the base branch: `git diff --unified=0 origin/main -- 'tests/*/Contracts/responses.txt' | grep -E '^-[^-]'` must print nothing.

## Wiring

```csharp
var builder = WebApplication.CreateSlimBuilder(args);
builder.Services.ConfigureHttpJsonOptions(o => o.SerializerOptions.TypeInfoResolverChain.Insert(0, AppJsonContext.Default));
builder.Services.AddProblemDetails();
builder.Services.AddExceptionHandler<DomainExceptionHandler>();
builder.Services.AddSingleton<IIssueStockStore, IssueStockStore>();   // one line per store

var app = builder.Build();
app.UseExceptionHandler();
app.MapFastSharpEndpoints();
app.Run();
```

- Every request and response type is listed in `AppJsonContext` (`[JsonSerializable(typeof(...))]`).
- Every store is registered by hand in `Program.cs`, one line per slice. Endpoints and groups are never registered by hand: never call `IssueStock.Map(...)` or `MapGroup` in `Program.cs` for something FastSharp maps.
- `DomainException` and its subtypes become `ProblemDetails` in one `IExceptionHandler`, which takes status and title from `ProblemMapping`. Handlers never catch them.

## AOT rules

- `<PublishAot>true</PublishAot>` in the API project, so `dotnet build` runs the trimming and AOT analyzers on every build.
- `<TreatWarningsAsErrors>true</TreatWarningsAsErrors>` for the whole solution. Fix IL2xxx and IL3xxx warnings; never suppress them.
- FastSharp diagnostics FS001 (two groups in a namespace), FS003 (duplicate route) and FS004 (endpoint that cannot be mapped) are errors; FS002 (near-miss group) is a warning and therefore an error too. Fix them; never suppress them.
- Minimal APIs only. No MVC, no MediatR, no AutoMapper, no assembly scanning, no `dynamic`, no `Activator`.

## Checks that prove it

1. `dotnet build` is clean (warnings are errors).
2. `dotnet publish -r linux-x64` produces a native binary with zero warnings. Record the binary size. **A clean build is not enough**: the build-time analyzers only check your code; warnings from packages appear only when ILC compiles the native binary. Run the publish (the Docker image build does it) and call one endpoint of the native binary before calling a change done.
3. HTTP tests in `<App>.Api.Tests` call every slice against a real PostgreSQL started by Docker Compose, including the error answers (400, 404, 409). The tests share one database and the test classes run in parallel, so:
   - Each test class's `WebApplicationFactory` caps its pool (`Maximum Pool Size=20` in the connection string), and the parallel classes together stay below PostgreSQL's `max_connections` (100 by default). Npgsql's default pool of 100 per factory exhausted the server in inventory run 4.
   - A test creates its own keys (a new SKU, a new id) and never asserts totals over the whole table. A list test filters by a key it owns; if a list has no such filter, every class that writes that table joins one xUnit collection (inventory run 4).
4. **Model-based HTTP property:** each area has one property that sends a random sequence of requests and compares status codes and bodies with reference models, one per aggregate, shared by all areas (see `property-testing`, "Reference models for HTTP properties"). When a slice is added to the area, add its request to that property's generator and its rule to the aggregate's model.
5. Rules that can race (like "stock never negative") get a concurrency test: many parallel requests, then check the invariant. Accept 409 from a lost race (`ConcurrencyConflictException`) as well as from the rule, and retry like a client when the test needs one request to win (inventory run 4).
6. Architecture tests: the domain references only the BCL, no slice uses another slice's namespace, slice file names start with the slice name, every error has an entry in `ProblemMapping` (see [One mapping](#one-mapping-from-errors-to-status-codes)), and no response field was removed, renamed or retyped (see [Response contract test](#response-contract-test)).

## Never

- Two slices in one file, or a slice calling another slice.
- Business rules in handlers or stores.
- Registration lists or reflection-based scanning for endpoints.
- Removing, renaming or retyping a field of an existing response, or a default value on a response parameter to keep old tests compiling.
