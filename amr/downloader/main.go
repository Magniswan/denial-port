package main

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const origin = "https://cb.tesbin.top"

var digest = regexp.MustCompile("^[a-f0-9]{64}$")
var ident = regexp.MustCompile("^[a-z0-9][a-z0-9.-]{0,63}$")

// The production build links the Go toolchain's bounded-window Zstd reader.
// Plain host builds and older AMRs continue to use the canonical gzip blobs.
var zstdReader func(io.Reader) io.Reader

type Alternative struct {
	Hash string
	Size int64
}

type Part struct {
	Zstd       *Alternative
	Name, Hash string
	Size       int64
	Component  bool
	Requires   []string
}
type Release struct {
	KernelBuild                                          string
	Profile, Arch, Kernel, Compatible, Previous, Version string
	Sequence, Protocol                                   int
	Parts                                                []Part
	Apps                                                 []App
}
type App struct{ Part, Title, Executable string }
type Mirror struct{ URL, Pin string }
type Launcher struct {
	AppID, Version, Hash, ABI string
	Size                      int64
}
type Reply struct {
	Launcher  Launcher
	Block     json.RawMessage
	Hash      string
	Mirrors   []Mirror
	Changelog []Change
}

func sum(b []byte) string { s := sha256.Sum256(b); return hex.EncodeToString(s[:]) }

func client(pin string) *http.Client {
	cfg := &tls.Config{MinVersion: tls.VersionTLS12}
	if pin != "" {
		// The authenticated catalog pins the exact private TLS certificate of each NAT node.
		cfg.ServerName = "denial-mirror.internal"
		cfg.InsecureSkipVerify = true
		cfg.VerifyConnection = func(cs tls.ConnectionState) error {
			if len(cs.PeerCertificates) == 0 || !digest.MatchString(pin) || sum(cs.PeerCertificates[0].Raw) != pin {
				return errors.New("镜像证书指纹不匹配")
			}
			cert := cs.PeerCertificates[0]
			now := time.Now()
			if now.Before(cert.NotBefore) || now.After(cert.NotAfter) {
				return errors.New("镜像证书已过期")
			}
			return nil
		}
	} else if ca, err := os.ReadFile(os.Getenv("DENIAL_CA")); err == nil {
		roots := x509.NewCertPool()
		if roots.AppendCertsFromPEM(ca) {
			cfg.RootCAs = roots
		}
	}
	t := http.DefaultTransport.(*http.Transport).Clone()
	t.TLSClientConfig = cfg
	t.DialContext = (&net.Dialer{Timeout: 5 * time.Second, KeepAlive: 30 * time.Second}).DialContext
	t.TLSHandshakeTimeout = 6 * time.Second
	t.ResponseHeaderTimeout = 8 * time.Second
	return &http.Client{Transport: t, Timeout: 8 * time.Minute, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
}

func decode(b []byte) (Reply, Release, error) {
	var e Reply
	var r Release
	if err := json.Unmarshal(b, &e); err != nil {
		return e, r, err
	}
	if sum(e.Block) != e.Hash {
		return e, r, errors.New("发布记录哈希校验失败")
	}
	if err := json.Unmarshal(e.Block, &r); err != nil {
		return e, r, err
	}
	if r.Protocol != 1 || r.Sequence < 1 || !digest.MatchString(r.Previous) || !ident.MatchString(r.Profile) || len(r.Parts) < 2 || len(r.Parts) > 64 || len(e.Mirrors) == 0 {
		return e, r, errors.New("不支持的发布记录")
	}
	seen := map[string]bool{}
	components := map[string]bool{}
	for _, p := range r.Parts {
		if !ident.MatchString(p.Name) || !digest.MatchString(p.Hash) || p.Size < 1 || p.Size > 2<<30 || seen[p.Name] {
			return e, r, errors.New("分包清单无效")
		}
		if z := p.Zstd; z != nil && (!digest.MatchString(z.Hash) || z.Size < 1 || z.Size >= p.Size) {
			return e, r, errors.New("Zstandard 分包信息无效")
		}
		for _, dep := range p.Requires {
			if !components[dep] {
				return e, r, fmt.Errorf("分包 %s 依赖未知或顺序错误的组件 %s", p.Name, dep)
			}
		}
		if p.Component && (p.Name == "shared" || p.Name == "program") {
			return e, r, errors.New("基础分包不能标记为可选组件")
		}
		components[p.Name] = p.Component
		seen[p.Name] = true
	}
	if r.Parts[0].Name != "shared" || !seen["program"] {
		return e, r, errors.New("缺少基础组件")
	}
	for _, m := range e.Mirrors {
		u, err := url.Parse(m.URL)
		if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.RawQuery != "" || (m.Pin != "" && !digest.MatchString(m.Pin)) {
			return e, r, errors.New("镜像地址无效")
		}
	}
	return e, r, nil
}

// A manifest predating app selection describes an all-inclusive release.
func appSelection(r Release, current, selection string, remove bool) ([]map[string]interface{}, []Part, error) {
	requested := map[string]bool{}
	if selection != "" {
		for _, id := range strings.Split(selection, ",") {
			requested[id] = true
		}
	}
	optional := map[string]bool{}
	rows := make([]map[string]interface{}, 0, len(r.Apps))
	parts := map[string]Part{}
	for _, part := range r.Parts {
		parts[part.Name] = part
	}
	// Keep the app selection across upgrades, but only count exact installed hashes as reusable.
	installedParts := map[string]string{}
	if current != "" {
		plan, err := os.ReadFile(filepath.Join(current, "installed.parts"))
		if err != nil && !os.IsNotExist(err) {
			return nil, nil, err
		}
		for _, line := range strings.Split(string(plan), "\n") {
			if fields := strings.Fields(line); len(fields) == 3 {
				installedParts[fields[0]] = fields[1]
			}
		}
	}
	for _, app := range r.Apps {
		part := parts[app.Part]
		if optional[app.Part] || part.Size == 0 || part.Component || app.Part == "shared" || app.Part == "program" ||
			app.Title == "" || len(app.Title) > 128 ||
			!strings.HasPrefix(app.Executable, "desktop-apps/opt/") || filepath.Clean(app.Executable) != app.Executable {
			return nil, nil, errors.New("应用目录无效")
		}
		installed := installedApp(current, app)
		var size int64
		needs := map[string]bool{app.Part: true}
		includeDependencies(r.Parts, needs)
		for id := range needs {
			if installedParts[id] != parts[id].Hash {
				size += parts[id].Size
			}
		}
		rows = append(rows, map[string]interface{}{"id": app.Part, "title": app.Title, "bytes": size, "installed": installed})
		optional[app.Part] = true
	}
	if remove && len(requested) == 0 {
		return nil, nil, errors.New("请选择要移除的应用")
	}
	for id := range requested {
		if !optional[id] {
			return nil, nil, fmt.Errorf("当前设备不提供应用 %s", id)
		}
	}
	for _, app := range r.Apps {
		installed := installedParts[app.Part] != "" || installedApp(current, app)
		if remove && requested[app.Part] {
			if !installed {
				return nil, nil, fmt.Errorf("应用尚未安装：%s", app.Title)
			}
			delete(requested, app.Part)
		} else if installed {
			requested[app.Part] = true
		}
	}
	for _, p := range r.Parts {
		if !optional[p.Name] && !p.Component {
			requested[p.Name] = true
		}
	}
	includeDependencies(r.Parts, requested)
	var plan []Part
	for _, p := range r.Parts {
		if requested[p.Name] {
			plan = append(plan, p)
		}
	}
	return rows, plan, nil
}

// decode requires dependencies to precede their consumers in installation order.
func includeDependencies(parts []Part, selected map[string]bool) {
	for i := len(parts) - 1; i >= 0; i-- {
		if selected[parts[i].Name] {
			for _, dep := range parts[i].Requires {
				selected[dep] = true
			}
		}
	}
}

func installedApp(current string, app App) bool {
	if current == "" {
		return false
	}
	info, err := os.Stat(filepath.Join(current, app.Executable))
	return err == nil && info.Mode().IsRegular() && info.Mode().Perm()&0111 != 0
}

// Keep a withdrawn app manageable offline while the library shows only apps
// offered by the latest catalog for this device.
func appendWithdrawnApps(rows []map[string]interface{}, current string, release Release) []map[string]interface{} {
	if current == "" {
		return rows
	}
	_, installed, err := readRelease(filepath.Join(current, "catalog.json"))
	if err != nil || installed.Profile != release.Profile {
		return rows
	}
	listed := make(map[string]bool, len(rows))
	for _, app := range release.Apps {
		listed[app.Part] = true
	}
	for _, app := range installed.Apps {
		if !listed[app.Part] && installedApp(current, app) {
			rows = append(rows, map[string]interface{}{"id": app.Part, "title": app.Title, "installed": true, "listed": false})
		}
	}
	return rows
}

func appExecutable(release Release, current, id string) (string, error) {
	for _, app := range release.Apps {
		if app.Part == id && ident.MatchString(id) && installedApp(current, app) &&
			filepath.Clean(app.Executable) == app.Executable && strings.HasPrefix(app.Executable, "desktop-apps/opt/") {
			return filepath.Join(current, app.Executable), nil
		}
	}
	return "", fmt.Errorf("当前安装没有可打开的应用 %s", id)
}

func readRelease(path string) (Reply, Release, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return Reply{}, Release{}, err
	}
	return decode(b)
}

type deviceIdentity struct {
	Arch, Kernel string
	Compatible   []string
}

func readDevice() (deviceIdentity, error) {
	var device deviceIdentity
	arch, err := exec.Command("uname", "-m").Output()
	if err != nil {
		return device, err
	}
	kernel, err := exec.Command("uname", "-r").Output()
	if err != nil {
		return device, err
	}
	device.Arch, device.Kernel = strings.TrimSpace(string(arch)), strings.TrimSpace(string(kernel))
	dt, err := os.ReadFile("/proc/device-tree/compatible")
	if err != nil {
		return device, errors.New("无法识别设备型号")
	}
	for _, item := range strings.Split(string(dt), "\x00") {
		if item != "" {
			device.Compatible = append(device.Compatible, item)
		}
	}
	if len(device.Compatible) == 0 {
		return device, errors.New("设备树没有提供型号")
	}
	return device, nil
}

func (d deviceIdentity) matches(r Release) bool {
	if r.KernelBuild != "" {
		build, err := exec.Command("uname", "-v").Output()
		if err != nil || strings.TrimSpace(string(build)) != r.KernelBuild {
			return false
		}
	}
	if r.Protocol != 1 || r.Arch != d.Arch || r.Kernel != d.Kernel {
		return false
	}
	for _, id := range d.Compatible {
		if id == r.Compatible {
			return true
		}
	}
	return false
}

func (d deviceIdentity) bundled(path string) (Release, error) {
	var profiles []Release
	b, err := os.ReadFile(path)
	if err != nil {
		return Release{}, err
	}
	if err := json.Unmarshal(b, &profiles); err != nil {
		return Release{}, err
	}
	var selected Release
	for _, p := range profiles {
		if d.matches(p) {
			if selected.Profile != "" {
				return Release{}, errors.New("内置目录匹配多个设备配置")
			}
			selected = p
		}
	}
	if selected.Profile == "" {
		return Release{}, fmt.Errorf("内置目录没有匹配的固件（%s，%s）", strings.Join(d.Compatible, " / "), d.Kernel)
	}
	return selected, nil
}

// Only this firmware shipped independent releases without a protocol-v1 manifest.
func (d deviceIdentity) legacy() bool {
	return d.matches(Release{Arch: "aarch64", Kernel: "5.10.160", Compatible: "rockchip,rk3562-orange-v10", Protocol: 1})
}

func (d deviceIdentity) installation(current string) (string, Release) {
	if current == "" {
		return "missing", Release{}
	}
	for _, name := range []string{"run-denial.sh", "display-session"} {
		info, err := os.Stat(filepath.Join(current, name))
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0111 == 0 {
			return "repair", Release{}
		}
	}
	path := filepath.Join(current, "catalog.json")
	_, r, err := readRelease(path)
	if os.IsNotExist(err) && d.legacy() {
		return "legacy", Release{}
	}
	if err != nil || !d.matches(r) {
		return "repair", Release{}
	}
	return "installed", r
}

func resolve(output, previous string) error {
	d, err := readDevice()
	if err != nil {
		return err
	}
	q := url.Values{"arch": {d.Arch}, "kernel": {d.Kernel}, "protocol": {"1"}, "compatible": d.Compatible}
	catalogClient := client("")
	catalogClient.Timeout = 12 * time.Second
	resp, err := catalogClient.Get(origin + "/denial/v1/resolve?" + q.Encode())
	if err != nil {
		return fmt.Errorf("无法连接应用目录，请检查网络后刷新：%w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode == 409 {
		return fmt.Errorf("此机型暂无适配版本（%s，内核 %s）", d.Compatible[0], d.Kernel)
	}
	if resp.StatusCode != 200 {
		return errors.New(resp.Status)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return err
	}
	e, r, err := decode(b)
	if err != nil {
		return err
	}
	if !d.matches(r) {
		return errors.New("发布记录与本机不符")
	}
	if prev, old, err := readRelease(previous); err == nil && old.Profile == r.Profile {
		if r.Sequence < old.Sequence || (r.Sequence == old.Sequence && e.Hash != prev.Hash) || (r.Sequence == old.Sequence+1 && r.Previous != prev.Hash) {
			return errors.New("发布历史发生回退或分叉")
		}
	}
	return os.WriteFile(output, b, 0600)
}
func attempt(m Mirror, p Part, path string) error {
	return downloadFile(m, p, path, p.Hash+".tar.gz")
}

// Keep stdout available for the launcher's filename and the catalog commands.
type transferProgress struct {
	onProgress                func()
	part                      Part
	done                      int64
	last                      time.Time
	ready, count, base, total int64
}

func newProgress(part Part, offset int64) *transferProgress {
	number := func(key string) int64 {
		n, _ := strconv.ParseInt(os.Getenv("DENIAL_TASK_"+key), 10, 64)
		return n
	}
	p := &transferProgress{part: part, done: offset, ready: number("READY"), count: number("COUNT"),
		base: number("BASE"), total: number("TOTAL")}
	if p.count < 1 || p.total < part.Size {
		p.ready, p.count, p.base, p.total = 0, 1, 0, part.Size
	}
	return p
}

func (p *transferProgress) stage(phase string) {
	fmt.Fprintf(os.Stderr, "DENIAL_TASK %s %s %d %d %d %d %d %d\n", phase, p.part.Name,
		p.ready, p.count, p.base, p.total, p.done, p.part.Size)
}

func (p *transferProgress) report() {
	p.stage("download")
	p.last = time.Now()
}

func (p *transferProgress) Write(data []byte) (int, error) {
	p.done += int64(len(data))
	if len(data) > 0 && p.onProgress != nil {
		p.onProgress()
	}
	if p.done == p.part.Size || time.Since(p.last) >= 100*time.Millisecond {
		p.report()
	}
	return len(data), nil
}

func downloadFile(m Mirror, p Part, path, filename string) error {
	return downloadWithIdleTimeout(m, p, path, filename, 20*time.Second)
}

func downloadWithIdleTimeout(m Mirror, p Part, path, filename string, idle time.Duration) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	defer f.Close()
	n, err := f.Seek(0, io.SeekEnd)
	if err != nil {
		return err
	}
	if n > p.Size {
		if err = f.Truncate(0); err != nil {
			return err
		}
		n = 0
	}
	progress := newProgress(p, n)
	progress.stage("connect")
	h := sha256.New()
	if n < p.Size {
		req, err := http.NewRequest("GET", strings.TrimRight(m.URL, "/")+"/"+filename, nil)
		if err != nil {
			return err
		}
		if m.Pin != "" {
			req.Host = "denial-mirror.internal"
		}
		if n > 0 {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-", n))
		}
		cl := client(m.Pin)
		defer cl.CloseIdleConnections()
		ctx, cancel := context.WithCancel(req.Context())
		defer cancel()
		resp, err := cl.Do(req.WithContext(ctx))
		if err != nil {
			return err
		}
		defer resp.Body.Close()
		if resp.StatusCode == 200 {
			n = 0
		} else if resp.StatusCode != 206 || resp.Header.Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", n, p.Size-1, p.Size) {
			return errors.New(resp.Status)
		}
		progress.done = n
		if n > 0 {
			progress.stage("resume")
		}
		if _, err = f.Seek(0, io.SeekStart); err != nil {
			return err
		}
		if n > 0 {
			if _, err = io.CopyN(h, f, n); err != nil {
				return err
			}
		}
		progress.report()
		// Give the next mirror the partial file if this response stops delivering bytes.
		timer := time.AfterFunc(idle, cancel)
		defer timer.Stop()
		progress.onProgress = func() { timer.Reset(idle) }
		if _, err = io.CopyN(io.MultiWriter(f, h, progress), resp.Body, p.Size-n); err != nil {
			if ctx.Err() != nil {
				return errors.New("下载长时间无响应")
			}
			return err
		}
	} else {
		progress.stage("verify")
		if _, err = f.Seek(0, io.SeekStart); err != nil {
			return err
		}
		if _, err = io.Copy(h, f); err != nil {
			return err
		}
	}
	progress.stage("verify")
	if hex.EncodeToString(h.Sum(nil)) != p.Hash {
		if err = f.Truncate(0); err != nil {
			return err
		}
		return errors.New("下载内容校验失败")
	}
	return f.Sync()
}
func versionParts(v string) ([3]int, error) {
	var numbers [3]int
	parts := strings.Split(v, ".")
	if len(parts) != 3 {
		return numbers, errors.New("启动器版本格式错误")
	}
	for i, part := range parts {
		n, err := strconv.Atoi(part)
		if err != nil || n < 0 || n > 999999 || strconv.Itoa(n) != part {
			return numbers, errors.New("启动器版本格式错误")
		}
		numbers[i] = n
	}
	return numbers, nil
}

func launcherUpdate(e Reply, installed, dir, family string) error {
	const appid = "8001779591038452"
	target := e.Launcher
	// Protocol-v1 launchers before 0.1.29 were all built for this family.
	if target.ABI == "" {
		target.ABI = "falcon-aarch64-glibc"
	}
	if target.ABI != family || !ident.MatchString(family) {
		return errors.New("启动器 ABI 与本机不匹配")
	}
	if target.AppID != appid || !digest.MatchString(target.Hash) || target.Size <= 0 || target.Size > 20<<20 {
		return errors.New("当前机型没有有效的 AMR 更新目标")
	}
	latest, err := versionParts(target.Version)
	if err != nil {
		return err
	}
	now, err := versionParts(installed)
	if err != nil {
		return err
	}
	newer := false
	for i := range latest {
		if latest[i] != now[i] {
			newer = latest[i] > now[i]
			break
		}
	}
	if !newer {
		fmt.Println("current")
		return nil
	}
	filename := appid + "." + strings.ReplaceAll(target.Version, ".", "_") + ".amr"
	remote := filename
	if family != "falcon-aarch64-glibc" {
		remote = "launchers/" + family + "/" + filename
	}
	part := Part{Name: "launcher", Hash: target.Hash, Size: target.Size}
	dest := filepath.Join(dir, filename)
	tmp := dest
	// Falcon may have refused a previous attempt after the download finished.
	// Only reuse that file when it still matches the freshly resolved catalog.
	if !matchesLauncher(dest, part) {
		tmp = filepath.Join(dir, target.Hash+".part")
		err = errors.New("没有可用的启动器镜像")
		for _, m := range e.Mirrors {
			err = downloadFile(m, part, tmp, remote)
			if err == nil {
				break
			}
		}
		if err != nil {
			return err
		}
	}
	z, err := zip.OpenReader(tmp)
	if err != nil {
		return err
	}
	defer z.Close()
	f, err := z.Open("manifest.json")
	if err != nil {
		return err
	}
	defer f.Close()
	var identity struct{ AppID, Version string }
	if err = json.NewDecoder(io.LimitReader(f, 1<<20)).Decode(&identity); err != nil {
		return err
	}
	if identity.AppID != appid || identity.Version != target.Version {
		return errors.New("AMR 内的应用或版本与发布目标不符")
	}
	if tmp != dest {
		if err = os.Rename(tmp, dest); err != nil {
			return err
		}
	}
	fmt.Println(filename)
	return nil
}

func matchesLauncher(path string, part Part) bool {
	f, err := os.OpenFile(path, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return false
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() != part.Size {
		return false
	}
	h := sha256.New()
	n, err := io.Copy(h, io.LimitReader(f, part.Size+1))
	return err == nil && n == part.Size && hex.EncodeToString(h.Sum(nil)) == part.Hash
}

// Falcon passes launch.lock on a variable descriptor, alongside display and
// input handles. os/exec preserves inherited descriptors without FD_CLOEXEC.
// Leave the foreground locks intact and pass only explicit ExtraFiles.
func startBackground(cmd *exec.Cmd) error {
	entries, err := os.ReadDir("/proc/self/fd")
	if err != nil {
		return err
	}
	for _, entry := range entries {
		if fd, err := strconv.Atoi(entry.Name()); err == nil && fd > 2 {
			syscall.CloseOnExec(fd)
		}
	}
	return cmd.Start()
}

// Preserve the find-style ./path<TAB>target format without spawning
// readlink for every library. Old manifests may use any traversal order.
func installationLinks(root string, check bool) error {
	expected := make(map[string]string)
	if check {
		data, err := os.ReadFile(filepath.Join(root, "installation.links"))
		if err != nil {
			return err
		}
		for _, line := range strings.Split(string(data), "\n") {
			if line == "" {
				continue
			}
			path, target, ok := strings.Cut(line, "\t")
			if !ok || target == "" || expected[path] != "" {
				return errors.New("invalid link manifest")
			}
			expected[path] = target
		}
	}
	var output strings.Builder
	err := filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.Type()&os.ModeSymlink == 0 {
			return nil
		}
		rel, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		link, err := os.Readlink(path)
		if err != nil {
			return err
		}
		key := "./" + rel
		if strings.ContainsAny(key+link, "\t\n") {
			return errors.New("invalid installation link")
		}
		if check {
			if expected[key] != link {
				return fmt.Errorf("unexpected link: %s", key)
			}
			delete(expected, key)
		} else {
			fmt.Fprintf(&output, "%s\t%s\n", key, link)
		}
		return nil
	})
	if err != nil {
		return err
	}
	if len(expected) != 0 {
		return errors.New("missing installation link")
	}
	if !check {
		_, err = io.WriteString(os.Stdout, output.String())
	}
	return err
}

func support(root string, in io.Reader, cl *http.Client, base string) error {
	var req struct {
		Action string
		Body   json.RawMessage
	}
	if json.NewDecoder(io.LimitReader(in, 8192)).Decode(&req) != nil ||
		(req.Action != "feedback" && req.Action != "donate" && req.Action != "status") {
		return errors.New("请求格式错误")
	}
	resp, err := cl.Post(base+"/denial/support/"+req.Action, "application/json", bytes.NewReader(req.Body))
	if err != nil {
		return errors.New("连接失败，请检查网络后重试")
	}
	defer resp.Body.Close()
	if resp.StatusCode == 429 {
		return errors.New("操作频繁，请稍后再试")
	}
	if resp.StatusCode != 200 && resp.StatusCode != 201 {
		return errors.New("服务暂不可用，请稍后再试")
	}
	var result struct {
		ID   any    `json:"id"`
		Paid *bool  `json:"paid,omitempty"`
		QR   string `json:"qr,omitempty"`
	}
	if json.NewDecoder(io.LimitReader(resp.Body, 32768)).Decode(&result) != nil {
		return errors.New("响应格式错误")
	}
	if req.Action == "donate" {
		id, ok := result.ID.(string)
		data, err := base64.StdEncoding.DecodeString(strings.TrimPrefix(result.QR, "data:image/png;base64,"))
		if !ok || !regexp.MustCompile("^DN[a-f0-9]{30}$").MatchString(id) || err != nil || !bytes.HasPrefix(data, []byte("\x89PNG\r\n\x1a\n")) {
			return errors.New("无法读取付款码")
		}
		old, _ := filepath.Glob(filepath.Join(root, ".payment-DN*.png"))
		for _, name := range old {
			os.Remove(name)
		}
		path := filepath.Join(root, ".payment-"+id+".png")
		f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			return errors.New("无法保存付款码")
		}
		_, err = f.Write(data)
		if f.Close() != nil || err != nil {
			return errors.New("付款码写入失败")
		}
		result.QR = "file://" + path
	} else {
		result.QR = ""
	}
	return json.NewEncoder(os.Stdout).Encode(result)
}

func run(a []string) error {
	if len(a) == 3 && a[1] == "support" {
		cl := client("")
		cl.Timeout = 48 * time.Second
		cl.Transport.(*http.Transport).ResponseHeaderTimeout = 39 * time.Second
		return support(a[2], os.Stdin, cl, origin)
	}
	if len(a) == 3 && (a[1] == "list-links" || a[1] == "check-links") {
		return installationLinks(a[2], a[1] == "check-links")
	}
	if len(a) == 5 && a[1] == "assist-worker" {
		return assistWorker(a[2], a[3], a[4])
	}
	if len(a) == 5 && a[1] == "assist-once" {
		return assistOnce(a[2], a[3], a[4])
	}
	if len(a) == 4 && strings.HasPrefix(a[1], "assist-") {
		return assist(a[2], a[3], a[1])
	}
	if handled, err := manage(a); handled {
		return err
	}
	if len(a) == 4 && a[1] == "snapshot" {
		return saveDiagnosticSnapshot(a[2], a[3])
	}
	if len(a) == 2 && a[1] == "legacy" {
		d, err := readDevice()
		if err != nil {
			return err
		}
		if !d.legacy() {
			return errors.New("旧版桌面与本机固件不匹配")
		}
		return nil
	}
	if (len(a) == 4 && a[1] == "preview") || ((len(a) == 5 || len(a) == 6) && a[1] == "status") {
		d, err := readDevice()
		if err != nil {
			return err
		}
		profile, previewErr := d.bundled(a[2])
		if a[1] == "status" {
			state, installed := d.installation(a[3])
			if installed.Profile != "" {
				profile = installed
			}
			active := ""
			failure := ""
			if len(a) == 6 {
				for _, name := range []string{"ticket", "ticket.revoke"} {
					if _, ok := assistStored(filepath.Join(a[5], "assist", name)); ok {
						active = "active"
					}
				}
				if data, err := os.ReadFile(filepath.Join(a[5], "launcher-updates/failed")); err == nil {
					failure = strings.TrimSpace(string(data))
				}
			}
			return json.NewEncoder(os.Stdout).Encode(map[string]string{
				"state": state, "profile": profile.Profile, "board": d.Compatible[0],
				"arch": d.Arch, "kernel": d.Kernel, "version": installed.Version, "launcher": a[4], "launcherFailure": failure, "assist": active})
		}
		if previewErr != nil {
			return previewErr
		}
		rows := make([]map[string]interface{}, 0, len(profile.Apps))
		for _, app := range profile.Apps {
			rows = append(rows, map[string]interface{}{"id": app.Part, "title": app.Title, "installed": installedApp(a[3], app)})
		}
		return json.NewEncoder(os.Stdout).Encode(rows)
	}
	if len(a) == 4 && a[1] == "resolve" {
		return resolve(a[2], a[3])
	}
	if len(a) < 3 {
		return errors.New("缺少安装清单")
	}
	e, r, err := readRelease(a[2])
	if err != nil {
		return err
	}
	switch a[1] {
	case "check":
		if len(a) != 6 {
			return errors.New("更新检查参数错误")
		}
		return describeUpdates(e, r, a[3], a[4], a[5])
	case "match":
		d, err := readDevice()
		if err != nil {
			return err
		}
		if !d.matches(r) {
			return errors.New("机型或固件与清单不匹配")
		}
		return nil
	case "launcher":
		if len(a) != 6 {
			return errors.New("启动器更新参数错误")
		}
		return launcherUpdate(e, a[3], a[4], a[5])
	case "app-path":
		if len(a) != 4 {
			return errors.New("请选择要打开的应用")
		}
		path, err := appExecutable(r, filepath.Dir(a[2]), a[3])
		if err != nil {
			return err
		}
		fmt.Println(path)
		return nil
	case "apps", "center-apps", "plan", "remove-plan":
		if len(a) != 5 {
			return errors.New("应用选择参数错误")
		}
		if (a[1] == "apps" || a[1] == "center-apps") && r.Apps == nil {
			return errors.New("旧版目录没有应用列表")
		}
		rows, plan, err := appSelection(r, a[3], a[4], a[1] == "remove-plan")
		if err != nil {
			return err
		}
		if a[1] == "apps" {
			return json.NewEncoder(os.Stdout).Encode(rows)
		}
		if a[1] == "center-apps" {
			return json.NewEncoder(os.Stdout).Encode(appendWithdrawnApps(rows, a[3], r))
		}
		for _, p := range plan {
			fmt.Println(p.Name, p.Hash, p.Size)
		}
		return nil
	case "list":
		for _, p := range r.Parts {
			fmt.Println(p.Name, p.Hash, strconv.FormatInt(p.Size, 10))
		}
		return nil
	case "id":
		fmt.Println(e.Hash)
		return nil
	case "unpack-zstd":
		if len(a) != 5 || zstdReader == nil {
			return errors.New("不支持 Zstandard")
		}
		for _, p := range r.Parts {
			if p.Name != a[3] || p.Zstd == nil {
				continue
			}
			f, err := os.OpenFile(a[4], os.O_RDONLY|syscall.O_NOFOLLOW, 0)
			if err != nil {
				return err
			}
			defer f.Close()
			h := sha256.New()
			n, err := io.Copy(h, io.LimitReader(f, p.Zstd.Size+1))
			if err != nil || n != p.Zstd.Size || hex.EncodeToString(h.Sum(nil)) != p.Zstd.Hash {
				return errors.New("Zstandard 分包校验失败")
			}
			if _, err = f.Seek(0, io.SeekStart); err != nil {
				return err
			}
			_, err = io.Copy(os.Stdout, zstdReader(f))
			return err
		}
		return errors.New("未找到 Zstandard 分包")
	case "fetch":
		if len(a) != 5 {
			return errors.New("分包参数错误")
		}
		for _, p := range r.Parts {
			if p.Name != a[3] {
				continue
			}
			// Keep the controller last. Spread requests over the direct mirrors.
			if len(e.Mirrors) > 1 {
				rand.Shuffle(len(e.Mirrors)-1, func(i, j int) { e.Mirrors[i], e.Mirrors[j] = e.Mirrors[j], e.Mirrors[i] })
			}
			if z := p.Zstd; z != nil && zstdReader != nil && os.Getenv("DENIAL_ACCEPT_ZSTD") == "1" {
				alt := Part{Name: p.Name, Hash: z.Hash, Size: z.Size}
				for _, m := range e.Mirrors {
					if err = downloadFile(m, alt, a[4]+".zst", z.Hash+".tar.zst"); err == nil {
						fmt.Println("zstd")
						return nil
					}
					fmt.Fprintln(os.Stderr, err)
				}
				fmt.Fprintln(os.Stderr, "Zstandard 镜像不可用，改用 gzip")
			}
			for _, m := range e.Mirrors {
				fmt.Printf("下载 %s（%.1f MB）\n", p.Name, float64(p.Size)/1e6)
				if err = attempt(m, p, a[4]); err == nil {
					return nil
				}
				fmt.Fprintln(os.Stderr, err)
			}
			return fmt.Errorf("%s 下载失败，请重试：%w", p.Name, err)
		}
	}
	return errors.New("未知安装操作或组件")
}
func main() {
	if err := run(os.Args); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
