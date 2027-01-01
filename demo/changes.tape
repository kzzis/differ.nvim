# Recording of a change request: proposed in the code, applied, then committed with an AI-written message.
# demo/record.sh changes [en|ja] runs this with VHS (https://github.com/charmbracelet/vhs).
Output "{{OUT}}.gif"
Output "{{OUT}}.mp4"
Require nvim

Set Shell "bash"
Set FontFamily "JetBrainsMono Nerd Font Mono"
Set FontSize 17
Set Width 1680
Set Height 940
Set Padding 16
Set Framerate 24
Set TypingSpeed 70ms
Set Theme { "name": "differ", "black": "#14161b", "red": "#ffc0b9", "green": "#b3f6c0", "yellow": "#fce094", "blue": "#a6dbff", "magenta": "#ffcaff", "cyan": "#8cf8f7", "white": "#e0e2ea", "brightBlack": "#4f5258", "brightRed": "#ffc0b9", "brightGreen": "#b3f6c0", "brightYellow": "#fce094", "brightBlue": "#a6dbff", "brightMagenta": "#ffcaff", "brightCyan": "#8cf8f7", "brightWhite": "#eef1f8", "background": "#14161b", "foreground": "#e0e2ea", "selection": "#4f5258", "cursor": "#e0e2ea" }

Hide
Type "cd {{REPO}} && clear && DEMO_SCENE=changes nvim -u {{INIT}} src/routes/orders.ts"
Enter
Sleep 1.5s
Show

Sleep 1.2s
# on the catch block, ask for a change
Type "32G"
Sleep 600ms
Type ":Differ ask"
Sleep 500ms
Enter
Sleep 1.2s
{{QUESTION}}
Sleep 500ms
Enter

# the AI answers; the first proposed change shows up in the code
Sleep 8s

# apply them one by one: each ga moves on to the next (the last one is in another file)
Type "ga"
Sleep 3s
Type "ga"
Sleep 3s
Type "ga"
Sleep 3.5s
# undo one and apply it again
Type "gu"
Sleep 2.5s
Type "ga"
Sleep 3s

# commit: the AI drafts the message from the conversation
Type ":Differ commit all"
Sleep 500ms
Enter
Sleep 5s
Type ":w"
Sleep 400ms
Enter
Sleep 3.5s
