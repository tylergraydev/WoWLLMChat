# WoW LLM Chat

Chat with an LLM from inside World of Warcraft.

WoW addons can't make HTTP calls, so this project bridges the gap with a two-part system: a lightweight in-game addon that sends questions through WoW's chat log, and a Python companion app that watches the log, calls OpenAI's API, and types the response back into WoW via simulated keyboard input.

## How It Works

```
┌─────────────┐    chat log file    ┌─────────────┐    HTTPS    ┌─────────┐
│  WoW Addon  │ ──────────────────► │  Python App │ ──────────► │ OpenAI  │
│  (LLMChat)  │ ◄────────────────── │  (Bridge)   │ ◄────────── │   API   │
└─────────────┘  keyboard simulate  └─────────────┘             └─────────┘
```

1. You type a message in the addon's chat frame
2. The addon prints `LLMQ:<id>:<text>` to the chat log (`WoWChatLog.txt`)
3. The companion app tails the log, picks up the query, and sends it to OpenAI
4. The response is split into chunks and typed back into WoW as `/llmr` slash commands
5. The addon assembles the chunks and displays the full response

## Installation

### Addon

Copy the `WoWLLMChat` folder into your WoW addons directory:

```
World of Warcraft/_retail_/Interface/AddOns/WoWLLMChat/
```

### Companion App

```bash
cd companion
pip install -r requirements.txt
cp config.example.json config.json
```

Edit `config.json` and set your OpenAI API key and WoW log path:

```json
{
    "openai_api_key": "sk-...",
    "model": "gpt-4o",
    "wow_log_path": "C:/Program Files (x86)/World of Warcraft/_retail_/Logs/WoWChatLog.txt"
}
```

## Usage

### In-Game

| Command | Description |
|---------|-------------|
| `/llmenable` | Toggle the addon on/off (disabled by default) |
| `/llm` | Open/close the chat frame |

### Companion App

```bash
cd companion
python llm_bridge.py
```

Or with a custom config path:

```bash
python llm_bridge.py --config /path/to/config.json
```

**Important:** WoW must be running in windowed or borderless windowed mode for keyboard simulation to work.

### Manual Testing

You can test the addon without the companion app by typing these slash commands directly:

```
/llmr 1 0 Hello world
/llmrd 1
```

## Config Options

| Key | Default | Description |
|-----|---------|-------------|
| `openai_api_key` | — | Your OpenAI API key (required) |
| `model` | `gpt-4o` | OpenAI model to use |
| `wow_log_path` | `.../_retail_/Logs/WoWChatLog.txt` | Path to WoW's chat log |
| `chunk_size` | `230` | Max characters per chunk (255 limit minus command overhead) |
| `inter_chunk_delay` | `0.15` | Seconds between chunk commands |
| `inter_command_delay` | `0.3` | Seconds before the done signal |
| `system_prompt` | `"You are a helpful World of Warcraft assistant..."` | System prompt for the LLM |
| `max_history` | `20` | Conversation messages to retain |

## Requirements

- World of Warcraft (retail, Interface 120001)
- Python 3.10+
- Windows (companion uses `pywin32` + `pyautogui` for window management)
- OpenAI API key
