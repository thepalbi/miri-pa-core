# Local setup

## Formatter

For configuring [`slang-format`](https://hudson-trading.github.io/slang-format/start/installing/) v0.1.1 (make sure the tag is correct to align with CI) as a local formatter, in Zed or mostly any editor (I imagine configuration is similar), see the following chunk:

```
  "languages": {
    "SystemVerilog": {
      "format_on_save": "on",
      "formatter": {
        "external": {
          "command": "slang-format",
        },
      },
    },
  },
```
