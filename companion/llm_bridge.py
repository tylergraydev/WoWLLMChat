"""
WoW LLM Bridge — Companion app that watches WoW's chat log for LLM queries,
sends them to OpenAI, and types chunked responses back into WoW via keyboard simulation.

Usage:
    python llm_bridge.py                        # uses config.json in same directory
    python llm_bridge.py --config path/to.json  # explicit config path
"""

import argparse
import json
import os
import re
import sys
import time

import pyautogui
import pyperclip
import win32gui
import win32con
from openai import OpenAI


# ──────────────────────────────────────────────
# Config
# ──────────────────────────────────────────────
DEFAULT_CONFIG = {
    "openai_api_key": "",
    "model": "gpt-4o",
    "wow_log_path": r"C:\Program Files (x86)\World of Warcraft\_retail_\Logs\WoWChatLog.txt",
    "chunk_size": 230,
    "inter_chunk_delay": 0.15,
    "inter_command_delay": 0.3,
    "system_prompt": "You are a helpful World of Warcraft assistant. Keep responses concise.",
    "max_history": 20,
}


def load_config(path: str) -> dict:
    with open(path, "r", encoding="utf-8") as f:
        user_cfg = json.load(f)
    cfg = {**DEFAULT_CONFIG, **user_cfg}
    if not cfg["openai_api_key"]:
        sys.exit("Error: openai_api_key is empty in config. Set your API key and try again.")
    return cfg


# ──────────────────────────────────────────────
# Log Watcher
# ──────────────────────────────────────────────
class WoWLogWatcher:
    """Tails WoW's chat log file for LLMQ: lines."""

    PATTERN = re.compile(r"LLMQ:(\d+):(.+)")

    def __init__(self, log_path: str):
        self.log_path = log_path
        self._fh = None
        self._seek_to_end()

    def _seek_to_end(self):
        try:
            self._fh = open(self.log_path, "r", encoding="utf-8", errors="replace")
            self._fh.seek(0, os.SEEK_END)
        except FileNotFoundError:
            print(f"[Watcher] Log file not found: {self.log_path}")
            print("[Watcher] Make sure chat logging is enabled in WoW (/chatlog) and the path is correct.")
            self._fh = None

    def poll(self) -> list[tuple[str, str]]:
        """Returns list of (message_id, text) for any new LLMQ lines."""
        if self._fh is None:
            self._seek_to_end()
            if self._fh is None:
                return []

        results = []
        while True:
            line = self._fh.readline()
            if not line:
                break
            m = self.PATTERN.search(line)
            if m:
                results.append((m.group(1), m.group(2).strip()))
        return results


# ──────────────────────────────────────────────
# WoW Input Sender
# ──────────────────────────────────────────────
class WoWInputSender:
    """Sends slash commands to WoW by pasting via clipboard + Enter."""

    def __init__(self, inter_chunk_delay: float = 0.15, inter_command_delay: float = 0.3):
        self.inter_chunk_delay = inter_chunk_delay
        self.inter_command_delay = inter_command_delay

    @staticmethod
    def _find_wow_window() -> int:
        """Find the WoW window handle."""
        hwnd = win32gui.FindWindow(None, "World of Warcraft")
        if not hwnd:
            hwnd = win32gui.FindWindow(None, "World of Warcraft (Windowed)")
        return hwnd

    @staticmethod
    def _bring_to_front(hwnd: int):
        """Bring the WoW window to the foreground."""
        if win32gui.IsIconic(hwnd):
            win32gui.ShowWindow(hwnd, win32con.SW_RESTORE)
        win32gui.SetForegroundWindow(hwnd)
        time.sleep(0.1)

    def send_command(self, command: str):
        """Type a slash command into WoW by opening chat, pasting, and pressing Enter."""
        hwnd = self._find_wow_window()
        if not hwnd:
            print("[Sender] WoW window not found!")
            return False

        self._bring_to_front(hwnd)
        time.sleep(0.05)

        # Press Enter to open chat
        pyautogui.press("enter")
        time.sleep(0.05)

        # Paste the command via clipboard
        pyperclip.copy(command)
        pyautogui.hotkey("ctrl", "v")
        time.sleep(0.05)

        # Press Enter to send
        pyautogui.press("enter")
        return True

    def send_chunked_response(self, msg_id: str, text: str, chunk_size: int):
        """Split text into chunks and send as /llmr commands, then /llmrd."""
        chunks = []
        for i in range(0, len(text), chunk_size):
            chunks.append(text[i:i + chunk_size])

        for idx, chunk in enumerate(chunks):
            cmd = f"/llmr {msg_id} {idx} {chunk}"
            success = self.send_command(cmd)
            if not success:
                return False
            time.sleep(self.inter_chunk_delay)

        time.sleep(self.inter_command_delay)
        self.send_command(f"/llmrd {msg_id}")
        return True

    def send_error(self, msg_id: str, error_text: str):
        """Send an error message back to WoW."""
        # Truncate to fit in one command
        truncated = error_text[:200]
        self.send_command(f"/llmre {msg_id} {truncated}")


# ──────────────────────────────────────────────
# LLM Bridge (main loop)
# ──────────────────────────────────────────────
class LLMBridge:
    def __init__(self, config: dict):
        self.config = config
        self.client = OpenAI(api_key=config["openai_api_key"])
        self.watcher = WoWLogWatcher(config["wow_log_path"])
        self.sender = WoWInputSender(
            inter_chunk_delay=config["inter_chunk_delay"],
            inter_command_delay=config["inter_command_delay"],
        )
        self.conversation: list[dict] = []
        self.max_history = config.get("max_history", 20)

    def _trim_history(self):
        while len(self.conversation) > self.max_history:
            self.conversation.pop(0)

    def _call_llm(self, user_text: str) -> str:
        self.conversation.append({"role": "user", "content": user_text})
        self._trim_history()

        messages = [{"role": "system", "content": self.config["system_prompt"]}]
        messages.extend(self.conversation)

        try:
            response = self.client.chat.completions.create(
                model=self.config["model"],
                messages=messages,
            )
            reply = response.choices[0].message.content.strip()
            self.conversation.append({"role": "assistant", "content": reply})
            return reply
        except Exception as e:
            raise RuntimeError(f"OpenAI API error: {e}")

    def run(self):
        print("=" * 50)
        print("  WoW LLM Bridge — Running")
        print(f"  Model: {self.config['model']}")
        print(f"  Log:   {self.config['wow_log_path']}")
        print("  Press Ctrl+C to stop")
        print("=" * 50)

        while True:
            try:
                queries = self.watcher.poll()
                for msg_id, text in queries:
                    print(f"\n[Query #{msg_id}] {text}")
                    try:
                        reply = self._call_llm(text)
                        print(f"[Reply #{msg_id}] {reply[:100]}{'...' if len(reply) > 100 else ''}")
                        self.sender.send_chunked_response(
                            msg_id, reply, self.config["chunk_size"]
                        )
                    except RuntimeError as e:
                        print(f"[Error #{msg_id}] {e}")
                        self.sender.send_error(msg_id, str(e))

                time.sleep(0.5)

            except KeyboardInterrupt:
                print("\n[Bridge] Shutting down.")
                break


# ──────────────────────────────────────────────
# CLI
# ──────────────────────────────────────────────
def main():
    parser = argparse.ArgumentParser(description="WoW LLM Bridge companion app")
    parser.add_argument(
        "--config",
        default=os.path.join(os.path.dirname(__file__), "config.json"),
        help="Path to config.json (default: config.json in same directory)",
    )
    args = parser.parse_args()

    if not os.path.isfile(args.config):
        sys.exit(
            f"Config file not found: {args.config}\n"
            f"Copy config.example.json to config.json and set your API key."
        )

    config = load_config(args.config)
    bridge = LLMBridge(config)
    bridge.run()


if __name__ == "__main__":
    main()
