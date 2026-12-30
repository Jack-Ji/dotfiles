package inkstone

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

// Apps started by Finder or the Windows shell need not inherit a login PATH.
// Only probe known installation directories, never the game project.
func nvimPaths(platform, home, programFiles, localAppData string) []string {
	var candidates []string
	add := func(dir string, parts ...string) {
		if dir != "" {
			candidates = append(candidates, filepath.Join(dir, filepath.Join(parts...)))
		}
	}
	switch platform {
	case "windows":
		add(programFiles, "Neovim", "bin", "nvim.exe")
		add(localAppData, "Programs", "Neovim", "bin", "nvim.exe")
		add(home, "scoop", "apps", "neovim", "current", "bin", "nvim.exe")
	case "darwin":
		add("/opt/homebrew", "bin", "nvim")
		add("/usr/local", "bin", "nvim")
	case "linux":
		add(home, ".local", "bin", "nvim")
		add(home, "dev", "neovim", "nvim-linux-"+linuxArch(runtime.GOARCH), "bin", "nvim")
		add("/usr/local", "bin", "nvim")
		add("/usr", "bin", "nvim")
	}
	return candidates
}

func linuxArch(arch string) string {
	if arch == "amd64" {
		return "x86_64"
	}
	return arch
}

func findNvim() (string, error) {
	if path := os.Getenv("KAIJU_NVIM"); path != "" {
		exe, err := exec.LookPath(path)
		if err != nil {
			return "", fmt.Errorf("KAIJU_NVIM: %w", err)
		}
		return filepath.Abs(exe)
	}
	if exe, err := exec.LookPath("nvim"); err == nil {
		return filepath.Abs(exe)
	}
	home, _ := os.UserHomeDir()
	for _, file := range nvimPaths(runtime.GOOS, home, os.Getenv("ProgramFiles"), os.Getenv("LOCALAPPDATA")) {
		if exe, err := exec.LookPath(file); err == nil {
			return exe, nil
		}
	}
	return "", fmt.Errorf("Neovim not found. Set KAIJU_NVIM to the executable path")
}

// Ensure the embedded editor and any subprocesses can find the same Neovim.
func childEnv(exe string) []string {
	raw := os.Environ()
	env := make([]string, 0, len(raw)+1)
	foundPath := false
	for _, s := range raw {
		key, old, ok := strings.Cut(s, "=")
		if ok && key == "KAIJU_EMBEDDED" {
			continue
		}
		if ok && (key == "PATH" || runtime.GOOS == "windows" && strings.EqualFold(key, "PATH")) {
			env = append(env, key+"="+filepath.Dir(exe)+string(os.PathListSeparator)+old)
			foundPath = true
			continue
		}
		env = append(env, s)
	}
	if !foundPath {
		env = append(env, "PATH="+filepath.Dir(exe))
	}
	return env
}
