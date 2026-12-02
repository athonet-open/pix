# On macOS pix forwards the SSH agent socket of Docker Desktop, not SSH_AUTH_SOCK.
exclude = if match?({:unix, :darwin}, :os.type()), do: [:linux], else: []

ExUnit.start(capture_log: true, exclude: exclude)
