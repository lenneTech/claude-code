# TypeScript Conventions

## `any` is the last resort

`any` switches the type checker off for everything it touches, and it spreads: one `res: any` makes every
`.map((u: any) => …)` after it untyped as well. The rule "every value has an explicit type" never means `: any`. When
you do not know a type, find it (model, generated type, framework export), or write `unknown` and narrow it.

**No `any` in code you write:** not `: any`, `as any`, `any[]`, `Record<string, any>`, `Promise<any>` or `<any>`.
What to write instead:

| Situation | Instead of `any` |
|---|---|
| A field that exists at runtime but not on the model, `(offer as any).tenantId` | Type the value as `Offer & { tenantId: string }`. Declaring the field on the model is a model change, not a typing fix: it adds a schema path and API output, and a `tenantId` path switches on the tenant plugin, which filters every query on that collection. Only where the ticket asks for it |
| Mongoose results from `toObject()`, `lean()` | Type what is really there, never the model class: a lean query result has `_id`, the string `id` that nest-server's `mongooseIdPlugin` stamps on every query result, and no methods, so `.lean<Offer[]>()` compiles while `o.securityCheck()` throws. `type OfferRaw = PlainObject<Offer> & { _id: Types.ObjectId }` (`PlainObject` from `@lenne.tech/nest-server`), then `.lean<OfferRaw[]>()`. A `toObject()` result has no `id` unless it is called with `{ virtuals: true }`: `PlainObject<Omit<Offer, 'id'>> & { _id: Types.ObjectId }`. `Offer.map(raw)` only where the class itself is needed (methods, `securityCheck`); it also drops fields the model does not declare |
| A query filter, `const where: any = {}` | `QueryFilter<Offer>` (Mongoose 9; `FilterQuery<Offer>` in 8) or the ORM's where type, built up typed |
| A partial write, `update(id, { contentBlocks } as any, so)` | The service's input type, or `Partial<OfferInput>` where the service accepts it |
| `serviceOptions \|\| ({} as any)` | `serviceOptions ?? {}` with the parameter typed `ServiceOptions` |
| `(serviceOptions.currentUser as any)?.id` | `serviceOptions.currentUser?.id` is typed already (`id`, `roles`); for the project's own user fields, type it as the project's `User` |
| A dictionary or dynamic JSON, `Record<string, any>` | `Record<string, unknown>`, or the concrete value type |
| Data from outside (request body without DTO, webhook, file, LLM output) | `unknown`, then a type guard or class-validator, then the narrowed type |
| `catch (error: any)` | `catch (error: unknown)`; the starter compiles with `strict: false`, where a bare `catch (error)` is still `any`. Typing a catch changes nothing it does: every condition stays, narrowed by property (`typeof error === 'object' && error !== null && 'code' in error && error.code === 11000`) or with the library's own guard (`isAxiosError`), never with `instanceof` of a class another package copy may throw. The message is `error instanceof Error ? error.message : String(error)`, and a log line keeps what `console.error` printed: message, stack, and the fields the handler reads |
| Request extras, `(req as any).cookies` | Express already types `req.cookies` as `any`, so type the read: `const cookies: Record<string, string \| undefined> = req.cookies` |
| A callback, `items.map((u: any) => …)` | Type the source; the parameter is inferred |
| A private member in a test or script, `(svc as any).buildHtml()` | `svc['buildHtml']()` keeps the types; better, test through the public API |
| An API test, `const res: any = await testHelper.rest(…)` | The expected shape: `const res: User = await testHelper.rest(…)`, `const res: { items: User[]; totalCount: number } = …`; an error answer as `{ message: string; statusCode?: number }` for REST (a validation error carries no `statusCode`) and `{ errors: { message: string }[] }` for GraphQL. `TestHelper.rest()` and `graphQl()` return `Promise<any>`, so the annotation is the only thing that types the rest of the test |
| A test double, `mockResolvedValue({ … } as any)` | The real type for a complete object, otherwise a minimal object `as unknown as SentMessageInfo` (test files only, the narrowest escape) |

**Where `any` stays:** the vendored framework cores (`src/core/`, `app/core/`) and generated files, which are not
edited here; a third-party API whose types are missing or wrong, where a correct type costs more than the code it
guards; a generic constraint that needs it, such as `(...args: any[]) => unknown`. Cores and generated files are
excluded from lint and get no comment. Every other `any` that stays carries the narrow suppression with its reason,
`// oxlint-disable-next-line typescript/no-explicit-any -- <reason>`, so lint stays green where the project denies
warnings, a reviewer can judge it and a later session can remove it (oxlint accepts the rule as `typescript/…` or
`@typescript-eslint/…`). A project from nest-server-starter 12.16.1 or older does not lint `no-explicit-any` at all,
and its `no-console` allows `debug` and `info`: find these by grep, not from lint output.

**Framework libraries and reusable modules: flexibility where it is needed, not everywhere.** In nest-server,
nuxt-extensions and ng-base, and in a project module built to be reused and overridden the same way, the consumer's
freedom to extend can rank above this rule, but only where it is sensible and right: an `any` stays at an extension
point that projects foreseeably fill with shapes of their own, such as a signature they override or a `map()` input of
a model they extend. A generic with a constraint (`T extends CoreModel = CoreModel`) or `unknown` often keeps that
freedom and the types, and then beats `any`. Where no project foreseeably needs another shape, the type is written like
anywhere else; flexibility nobody uses only hides errors. Internal code and tests are narrowed freely. An `any` in an
exported signature (parameter, return type, generic default, public property) is narrowed only as a planned MINOR
with a migration guide, because every project pins the library exactly and a narrower type breaks it on the next
update. When a test breaks, settle what is right instead of reverting by reflex: a test whose types pinned a wrong or
needlessly loose assumption gets new types, a library test that breaks on a narrower public type is consumer evidence
and the type stays, and assertions never get weaker for a type. These libraries do not lint `no-explicit-any`, so
their `any` needs no suppression comment. Everywhere else, in ordinary project code, `any` stays almost never.

Measured on 2026-12-12 over 61 local lenne.Tech repositories, outside the vendored cores and generated files: about
9,500 explicit `any` in tests, 3,200 in backend and 1,500 in frontend code. The most common forms were casts to reach a
field the model does not declare, `Record<string, any>` for dynamic data, untyped `testHelper` results with the
untyped callbacks they cause, and `catch (error: any)`. Almost every one had a type at hand.

## Suppression comments are the last resort too

`eslint-disable`, `oxlint-disable`, `@ts-ignore`, `@ts-expect-error` and `@ts-nocheck` silence a check instead of
satisfying it. Measured on 2026-12-12 in the same repositories: about 510 of them outside the vendored cores, 87 %
without a reason. The rules silenced most were `require()` imports (161), `no-console` (104) and `no-explicit-any` (52),
and each of those has a fix that needs no comment: an `import`, Nest's `Logger`, the type.

- **Fix the cause first.** A suppression is right only where the cause lies outside the project and a fix costs more
  than the code it guards: a library's missing or wrong types, a control character a regex matches on purpose.
- **The narrowest form:** `-next-line` with the one rule named, never a file-wide or rule-less disable, never
  `@ts-nocheck`.
- **`@ts-expect-error`, not `@ts-ignore`:** it fails once the error is gone, so the comment cannot outlive its reason.
- **The reason on the same line:** `// oxlint-disable-next-line no-control-regex -- strips terminal escape codes`,
  `// @ts-expect-error -- undici's dispatcher option is missing from the fetch types`.
- **Never to turn a red `check` green.** In the check loop a suppression is no fix (`running-check-script`, Step 6).

## Options Object Pattern for Optional Parameters

**Always use an options object for optional parameters instead of positional parameters:**

```typescript
// ❌ WRONG: Positional optional parameters
async function createUser(
  name: string,
  age?: number,
  email?: string,
  role?: string
) {}

// Problematic usage - must fill previous params with null
createUser('Max', null, null, 'admin');
```

```typescript
// ✅ CORRECT: Options object pattern
async function createUser(
  name: string,
  options?: {
    age?: number;
    email?: string;
    role?: string;
  }
) {}

// Clean usage - only set what you need
createUser('Max', { role: 'admin' });

// Easy to extend without breaking existing calls
createUser('Max', { role: 'admin', department: 'IT' });
```

**Benefits:**
- Self-documenting (parameter names visible at call site)
- Order-independent
- Extensible without breaking changes
- Better IDE autocompletion

**Convention:** First parameter is the main required value, second parameter is the options object.

## Model Property Initialization (`= undefined`)

**Initialize every Model property with `= undefined`** (e.g. `name?: string = undefined;`), even required ones.

The starter sets `useDefineForClassFields: true` (with `experimentalDecorators` + `emitDecoratorMetadata`). Decorators are unaffected — legacy decorators apply to the **prototype**, so `@UnifiedField`/`@Prop`/class-validator metadata is emitted whether or not the property has an initializer. **But** a property declared without an initializer (`name!: string;`) does NOT show up in `Object.keys(new Model())` at runtime — and `CoreModel.map()` iterates `Object.keys`, so it would **silently skip** the field during mapping. The `= undefined` initializer makes the property enumerable on a fresh instance.

- **Models:** `= undefined` is mandatory (mapping depends on it).
- **Inputs / DTOs:** initialization is irrelevant — inputs are populated via `plainToInstance`, not `map()`. Don't require it there.
- Do NOT switch `useDefineForClassFields` to `false` to "fix" this — it is intentional and harmless with legacy decorators. The `= undefined` convention is the correct fix.
- Never use the `declare` keyword for decorated properties — it removes the field from emit and breaks decorators.

## Inputs do NOT need to extend `CoreInput`

The CrudService never calls `input.map()`. `prepareInput` transforms the payload via `plainToInstanceClean(InputClass, input)` when the input class has no static `map()`, using the `@Type`/`@ValidateNested` metadata that `@UnifiedField` already emits. `CoreInput` only adds convenience `undefined`-stripping that `prepareInput` (`removeUndefined: true`) already does. **Do not flag an input for not extending `CoreInput`** — it is a valid, intentional pattern.
