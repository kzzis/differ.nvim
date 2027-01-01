# Recording of the guided tour (demo/record.sh runs this with VHS: https://github.com/charmbracelet/vhs).
# DEMO_LANG and DEMO_OUT are set by record.sh.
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
Type "cd {{REPO}} && clear && nvim -u {{INIT}} src/routes/orders.ts"
Enter
Sleep 1.5s
Show

Sleep 1.5s
# select the handler and ask for a tour of it
Type "12G"
Sleep 400ms
Type "V"
Sleep 300ms
Type@40ms "jjjjjjjjjjjjjjjjjjjjjjjj"
Sleep 800ms
Type ":Differ tour"
Sleep 600ms
Enter
Sleep 1.5s
{{QUESTION}}
Enter

# the AI reads the code, then the code window jumps to step 1
Sleep 7s

# step through the tour, across files
Enter
Sleep 3s
Enter
Sleep 4.5s
Enter
Sleep 3.5s
Enter
Sleep 3.5s
# one step back, and on again
Backspace
Sleep 2s
Enter
Sleep 2s
Enter
Sleep 3.5s
Enter
Sleep 5s

# the chat lists every step: jump straight to one
Ctrl+W
Type "l"
Sleep 800ms
Type "gg"
Sleep 300ms
Type "/stock.ts:5"
Enter
Sleep 1.2s
Enter
Sleep 3.5s

# end the tour: the marks and the notes go away
Type "q"
Sleep 2.5s
