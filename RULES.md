# Writing Lumin rules

Rules inherit from `Lumin::Rule`. A rule may subscribe to Prism node types,
run once for each source, or use both hooks. The dispatcher combines all node
subscriptions into one AST walk.

```ruby
module Lumin
  module Rules
    module Lint
      class NoEval < Lumin::Rule
        MSG = "avoid eval"

        on :call_node do |node|
          add_offense(node.message_loc, message: MSG) if node.name == :eval
        end
      end
    end
  end
end
```

Configuration defaults declare all supported rule-specific keys:

```ruby
default_config max: 120
safe false
```

Pass a correction block to make an offense correctable. The block is evaluated
only during `--fix` and receives an `Astel::Rewriter`:

```ruby
add_offense(node.location, message: MSG) do |rewriter|
  rewriter.replace(node.location, "replacement")
end
```

Rules are registered when their class inherits from `Lumin::Rule`. A plugin gem
should require `lumin`, define its rules under its own module, then call
`Lumin.register_plugin(MyPlugin::Rules)`. Plugin rule classes must still have
stable, named constants so configuration names and cache keys remain stable.

Rule tests can include the helper style used by Lumin itself:
`expect_offense(code, rule: "Lint/NoEval")` and
`expect_correction(code, corrected, rule: "Lint/NoEval")`.
