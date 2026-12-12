# TypeScript Standards

## Table of Contents

- [Rule: No Implicit any](#rule-no-implicit-any)
- [`any` is the last resort](#any-is-the-last-resort)
- [Variables](#variables)
- [Functions](#functions)
- [Vue Composition API](#vue-composition-api)
- [Props & Emits](#props--emits)
- [Generated Types (REQUIRED)](#generated-types-required)
- [Anti-Patterns](#anti-patterns)

---

## Rule: No Implicit `any`

Every variable, parameter, and return value has an explicit type.

## `any` is the last resort

An explicit type never means `: any`. `any` switches the type checker off for everything it touches, and it spreads:
one `data: any` makes every `.map((x: any) => …)` after it untyped as well. When you do not know a type, find it
(generated type, component's own props, framework export), or write `unknown` and narrow it.

**No `any` in code you write:** not `: any`, `as any`, `any[]`, `Record<string, any>`, `Promise<any>` or `<any>`.
What to write instead:

| Situation | Instead of `any` |
|---|---|
| API data | The generated type from `types.gen.ts` (`SeasonDto`), never `any` and never a hand-written interface |
| A form input, `modelValue?: any` | A generic component, `<script setup lang="ts" generic="T">` with `modelValue?: T`, or the concrete union |
| Form initial values, `initialValues: props.company as any` | The schema's type (`InferInput<typeof schema>` for valibot), mapped from the DTO field by field |
| A dictionary or dynamic JSON, `Record<string, any>`, `[key: string]: any` | `Record<string, unknown>`, or the concrete value type |
| An API error or anything from outside (`localStorage`, `postMessage`, a third-party callback) | `unknown`, then a type guard; `parseError()` / `translateError()` for backend errors |
| `catch (error: any)` | `catch (error)` (it is `unknown` under the app's `strict`), then `error instanceof Error ? error.message : String(error)`. Every condition the catch had stays, narrowed by property (`'statusCode' in error`) or the library's guard, never dropped for the type |
| A DOM event, `(event: any)` | `Event`, `MouseEvent`, `KeyboardEvent`, `InputEvent`, narrowed with `event.target instanceof HTMLInputElement` |
| A callback, `items.map((x: any) => …)` | Type the source (`ref<SeasonDto[]>`); the parameter is inferred |
| A global, `(window as any).foo` | `interface Window { foo?: Foo }` in a `.d.ts` without imports, or `declare global { interface Window { foo?: Foo } }` in one that is a module (`export {}`); without either the augmentation fails with TS2669 |
| A sort by a dynamic key, `(a as any)[prop]` | `prop: keyof SeasonDto`, so `a[prop]` is typed |

**Where `any` stays:** the vendored framework core (`app/core/`) and generated files, which are not edited here and
are excluded from lint, so they get no comment; a third-party API whose types are missing or wrong, where a correct
type costs more than the code it guards. Such an `any` in project code carries the narrow suppression with its
reason, `// oxlint-disable-next-line typescript/no-explicit-any -- <reason>` (oxlint accepts `typescript/…` and
`@typescript-eslint/…`), so lint stays green where the project denies warnings, a reviewer can judge it and a later
session can remove it. In nuxt-extensions and ng-base, and in a project composable or component built for reuse, an
`any` stays only at an extension point consumers foreseeably fill with shapes of their own (a generic with a
constraint is often the better tool); everything else is typed. In nuxt-extensions and ng-base an `any` in an
exported signature is narrowed only as a planned MINOR with a migration guide, because every project pins them
exactly. A test that breaks on a narrower type is checked: its types are adjusted where they pinned a wrong or
needlessly loose assumption, its assertions never get weaker, and a library test that breaks on a narrower public type
is consumer evidence, so the type stays.
The rules and the measurement behind them, backend included: `generating-nest-servers` →
`reference/typescript-conventions.md`, "`any` is the last resort".

**Suppression comments follow the same rule** (same file, "Suppression comments are the last resort too"): fix the
cause first; where a suppression is right, `-next-line` with the one rule named, `@ts-expect-error` instead of
`@ts-ignore`, and the reason after `--` on the same line. oxlint lints only the `<script>` block and has no
`vue/no-v-html` rule, so no lint flags `v-html` and such a comment in a template does nothing. Every `v-html` a change
adds is a review item: its content is sanitized (DOMPurify) or comes from trusted code, and a template comment says
which, because unsanitized `v-html` is an XSS path.

## Variables

```typescript
// Primitives
const name: string = 'value'
const count: number = 0
const active: boolean = true

// Arrays
const items: SeasonDto[] = []

// Nullable
const season: SeasonDto | null = null

// Unions
const status: 'active' | 'inactive' = 'active'
```

## Functions

```typescript
// Sync
function process(input: string): void { }

// Async
async function fetch(id: string): Promise<SeasonDto | null> { }

// Arrow
const handle = (event: MouseEvent): void => { }
```

## Vue Composition API

```typescript
// ref - always with type parameter
const count = ref<number>(0)
const user = ref<UserDto | null>(null)
const items = ref<SeasonDto[]>([])

// reactive - with interface
interface FormState {
  title: string
  description: string
}
const state = reactive<FormState>({ title: '', description: '' })

// computed - with return type
const active = computed<SeasonDto[]>(() => items.value.filter(i => i.active))
```

## Props & Emits

```typescript
// Props
interface Props {
  season: SeasonDto
  editable?: boolean
}
const props = withDefaults(defineProps<Props>(), { editable: false })

// Emits
const emit = defineEmits<{
  update: [value: string]
  submit: [data: FormData]
}>()
```

## Generated Types (REQUIRED)

**Backend DTO types come from the generated files, not from custom interfaces.**

```typescript
//  ALWAYS use generated types for backend data
import type { SeasonDto, CreateSeasonDto } from '~/api-client/types.gen'
import { seasonControllerGet } from '~/api-client/sdk.gen'

//  Extend generated types for UI-specific properties
interface SeasonWithUI extends SeasonDto {
  isSelected: boolean
}

//  Custom interfaces ONLY for frontend-only state
// app/interfaces/filter.interface.ts
interface FilterState {
  searchQuery: string
  sortBy: 'name' | 'date'
}
```

### If Generated Types Are Missing

**Prerequisites:** the backend API is running.

```bash
# 1. Start API
cd projects/api && pnpm run start:dev

# 2. Generate types
pnpm run generate-types
```

**Regenerate the types instead of writing manual DTOs as a workaround.**

## Anti-Patterns

```typescript
//  FORBIDDEN: Custom interfaces for backend DTOs
// app/interfaces/season.interface.ts
interface Season {
  id: string
  name: string
}

//  Use generated types
import type { SeasonDto } from '~/api-client/types.gen'

//  Implicit any
const data = null
function process(input) { }
const items = []

//  Explicit types
const data: SeasonDto | null = null
function process(input: string): void { }
const items: SeasonDto[] = []
```
