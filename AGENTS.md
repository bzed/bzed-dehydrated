# Instructions for coding agents

These instructions apply to all work in this repository. `CLAUDE.md` is a link to this file.

## Documentation

### Language

Write all documentation in ASD-STE100 Simplified Technical English. Follow the standard to about 80%. If a rule makes the text unclear, write the clear text.

This applies to:

- `README.md` and `CHANGELOG.md`.
- The puppet-strings comments in `manifests/`, `types/` and `lib/` (`@summary`, `@param`, `@example`, `@note` and the descriptions).
- The `desc` strings of the custom types, their parameters and their properties in `lib/puppet/type/`.

Apply these rules:

- Write procedural sentences with a maximum of 20 words. Write descriptive sentences with a maximum of 25 words.
- Write one instruction in each sentence. Use the imperative: "Set `force` to `true` to ...".
- Use the active voice and simple tenses: simple present, simple past, simple future.
- Do not use "-ing" forms as verbs.
- Use one word for one meaning. Use these terms: "dehydrated host", "certificate", "CSR", "private key", "request", "hook script", "Puppet run".
- Use simple words: "use" not "utilize", "make sure" not "ensure", "get" not "obtain", "if" not "in case", "show" not "indicate", "before" not "prior to".
- Keep technical names (parameters, classes, types, file paths, commands) as they are. Put them in backticks.
- Write the articles ("the", "a"). Do not write contractions, idioms or jokes.
- Use numbered lists for steps. Use vertical lists for more than 3 items.
- Start a note with `**Note:**` and a warning with `**Warning:**`. A warning gives the instruction first, then the reason.

### Content

- Describe only what the code does. Read the code before you write about a parameter, a default or a behaviour.
- Give each class, defined type, function, type alias and custom type a real `@summary`. Keep the `@summary` on one line, below 140 characters.
- Give each parameter exactly one `@param` entry with the exact parameter name.
- Make sure that the code in each `@example` is valid Puppet code.
- Mark classes and defined types that users must not use directly with `@api private`.
- Do not split a `desc` string with string concatenation. puppet-strings cannot parse it.
- Do not link to line numbers (`file.pp#L12`). They become wrong when the file changes.

### REFERENCE.md

`REFERENCE.md` is generated from the puppet-strings comments. Do not edit it by hand.

1. Change the documentation comments in the code.
2. Run `bundle exec rake strings:generate:reference`.
3. Commit `REFERENCE.md` together with the change.

**Note:** CI runs `rake validate`, which fails if `REFERENCE.md` does not match the code.

### GitHub Pages

The workflow `.github/workflows/pages.yml` builds the HTML documentation and publishes it for each push to `master`. Do not commit generated HTML. Do not use the `gh-pages` branch or `rake strings:gh_pages:update`.

## Checks

Run these commands before you commit:

    bundle exec rake validate lint check rubocop
    bundle exec rake spec
