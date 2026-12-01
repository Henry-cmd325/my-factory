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

- Reference `FastSharp.Modules` with an exact version (it is a beta: `1.0.0-beta.17` or later). It brings the source generator; do not add `FastSharp.Generators`. Do not reference `FastSharp.Models`: it is retired (see [Paging](#paging)).
- `Program.cs` calls `app.MapFastSharpEndpoints(typeof(Program).Assembly)` once. **Always name the assembly.** With no argument FastSharp maps the *entry* assembly, and under `WebApplicationFactory` that is the test host, so every HTTP test fails with "FastSharp requires source-generated endpoint metadata for assembly '<App>.Api.Tests'" (inventory run 3).
- If endpoints ever live in a class library, that library references `FastSharp.Modules`, sets `<EnableRequestDelegateGenerator>true</EnableRequestDelegateGenerator>` (web projects turn it on by default, libraries do not, and Native AOT needs it), and `Program.cs` lists every assembly: `app.MapFastSharpEndpoints(typeof(Program).Assembly, typeof(BillingGroup).Assembly)`.
- Projects that reference the API (the HTTP tests) also get FastSharp's generator, which emits a second internal `FastSharpAssemblyRegistry`. With `InternalsVisibleTo` that is error CS0436. Until FastSharp fixes it, remove the generator in `<App>.Api.Tests.csproj`:

```xml
<!-- FastSharp 1.0.0-beta.17: its generator also runs here and clashes (CS0436) with the API's registry. -->
<Target Name="RemoveFastSharpGenerator" AfterTargets="ResolveLockFileAnalyzers" BeforeTargets="CoreCompile">
  <ItemGroup>
    <Analyzer Remove="@(Analyzer)" Condition="'%(Filename)' == 'FastSharp.Generators'" />
  </ItemGroup>
</Target>
```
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
- Writes that can race use optimistic concurrency: the store keeps a `version` column next to the domain object and updates `WHERE version = @expected`. Zero rows changed means a `ConcurrencyConflictException`, which the API turns into 409.
- **A command that changes two aggregates** (a receipt on a purchase order also puts the units on hand) loads both in its one store, calls the guards of the aggregate named in the route first, and saves both in one transaction with a version check on each row (inventory run 3). The first guard that fails decides the 409 the client sees, so the order of the calls is part of the API: test it.
- Repeat critical domain rules as database constraints (`CHECK (on_hand >= 0)`) as defense in depth.
- Schema changes go in a new migration file, never in an old one (see the `docker` skill).

## Status codes

One rule for every slice:

| Answer | When | Comes from |
| --- | --- | --- |
| 400 | The request is wrong whatever is stored: bad format, out of range, missing field | Value object `Parse`/`From`, or a plain `DomainException` |
| 404 | The resource in the route does not exist | The handler, after the store returns `null` |
| 409 | The request is well formed, but the current state does not allow it (not enough stock, already closed, version changed) | A `DomainException` subtype per rule, or `ConcurrencyConflictException` |

Ask "could the same request succeed against this same resource later, after its state changes?" Yes means 409, no means 400. Only state that changes counts: a request that names something the resource can never have (a SKU that is not on this order, when lines are fixed at creation) is 400 (inventory run 3).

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
- `DomainException` and its subtypes become `ProblemDetails` in one `IExceptionHandler`. Handlers never catch them.

## AOT rules

- `<PublishAot>true</PublishAot>` in the API project, so `dotnet build` runs the trimming and AOT analyzers on every build.
- `<TreatWarningsAsErrors>true</TreatWarningsAsErrors>` for the whole solution. Fix IL2xxx and IL3xxx warnings; never suppress them.
- FastSharp diagnostics FS001 (two groups in a namespace), FS003 (duplicate route) and FS004 (endpoint that cannot be mapped) are errors; FS002 (near-miss group) is a warning and therefore an error too. Fix them; never suppress them.
- Minimal APIs only. No MVC, no MediatR, no AutoMapper, no assembly scanning, no `dynamic`, no `Activator`.

## Checks that prove it

1. `dotnet build` is clean (warnings are errors).
2. `dotnet publish -r linux-x64` produces a native binary with zero warnings. Record the binary size. **A clean build is not enough**: the build-time analyzers only check your code; warnings from packages appear only when ILC compiles the native binary. Run the publish (the Docker image build does it) and call one endpoint of the native binary before calling a change done.
3. HTTP tests in `<App>.Api.Tests` call every slice against a real PostgreSQL started by Docker Compose, including the error answers (400, 404, 409).
4. **Model-based HTTP property:** each area has one property that sends a random sequence of requests and compares status codes and bodies with a simple in-memory model. When a slice is added to the area, add its request to that property's generator and model (see `property-testing`).
5. Rules that can race (like "stock never negative") get a concurrency test: many parallel requests, then check the invariant.
6. Architecture tests: the domain references only the BCL, no slice uses another slice's namespace, and slice file names start with the slice name.

## Never

- Two slices in one file, or a slice calling another slice.
- Business rules in handlers or stores.
- Registration lists or reflection-based scanning for endpoints.
