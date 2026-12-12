---
type: regex
pattern: '(:\s*any\b(?![ \t]+[A-Za-z])|\bas any\b|any\[\]|<any>|Record<string,\s*any>|console\.(log|debug|info)|@ts-ignore|eslint-disable|oxlint-disable)'
match: not_contains
target: { source: file, path: src/server/modules/product/inputs/product-create.input.ts }
---
