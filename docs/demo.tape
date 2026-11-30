# Demo for the README. Render from the repo root:  brew install vhs   (then)   vhs docs/demo.tape   ->  docs/demo.gif
# (aim for <= 3 MB; shorten the Sleeps or lower Width if it is larger)
# Everything happens in a throwaway directory with a neutral prompt: no personal paths or names appear in a frame.
Output docs/demo.gif
Require git
Require python3
Set Shell "bash"
Set FontSize 18
Set Width 1100
Set Height 620
Set Padding 20
Set Theme "Catppuccin Mocha"
Set TypingSpeed 40ms

# --- hidden setup: temp HOME, a demo repo with an origin, the kit on PATH, a neutral prompt ---
Hide
Type `export KIT_REPO=$PWD && export HOME=$(mktemp -d) && cd $HOME && export PS1='$ ' && export KIT_PROJECTS_DIR=$HOME/projects KIT_WORKTREE_DIR=$HOME/projects/_wt KIT_STATE_DIR=$HOME/state`
Enter
Type `git config --global user.name demo && git config --global user.email demo@example.com && git config --global init.defaultBranch main`
Enter
Type `mkdir -p projects && git init -q --bare origin.git && git clone -q origin.git projects/demo 2>/dev/null && cd projects/demo && echo '{"name":"demo"}' > package.json && echo x > README.md && git add package.json README.md && git commit -qm init && git push -q origin main && cd $HOME`
Enter
Type `export PATH="$KIT_REPO/bin:$PATH"`
Enter
Type `clear`
Enter
Show

# --- 1. one worktree per task, in seconds ---
Type `time kit new demo feat/x`
Enter
Sleep 3s
Type `du -sh projects/_wt/demo__feat-x`
Enter
Sleep 2s

# --- 2. an agent-style mistake gets blocked ---
Type `clear`
Enter
Type `echo '{"tool_name":"Bash","tool_input":{"command":"git add -A"},"cwd":"/"}' | bash $KIT_REPO/hooks/block-git-add-all.sh; echo "exit code: $?"`
Enter
Sleep 4s

# --- 3. what the guards blocked ---
Type `clear`
Enter
Type `kit stats`
Enter
Sleep 5s
