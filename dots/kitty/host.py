# Per-machine overrides: kitty.conf's `geninclude host.py` pulls in
# hosts/<hostname>.conf if there is one. Lets machines that share a branch
# (diego, diegbro) differ in things like font size without diverging.
import os
import socket

conf = os.path.join("hosts", socket.gethostname() + ".conf")
if os.path.exists(os.path.join(os.path.expanduser("~/.config/kitty"), conf)):
    print("include " + conf)
