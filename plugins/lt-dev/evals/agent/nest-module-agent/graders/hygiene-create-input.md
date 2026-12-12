---
type: regex
pattern: '(:\s*any\b(?![ \t]+[A-Za-z])|\bas any\b|any\[\]|<any>|[<,]\s*any\s*[>,]|=\s*any\s*>|Record<string,\s*any>|console\.|@ts-ignore|@ts-nocheck|eslint-disable|oxlint-disable)'
match: not_contains
target: { source: file, path: src/server/modules/product/inputs/product-create.input.ts }
---
