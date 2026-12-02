(() => {
  const params = ctx.params || {};
  const user = params.user || "";
  const password = params.password || "";
  // 配置参数
  const retryCountLimit =
    params.retryCount !== undefined ? params.retryCount : 10;
  const retryIntervalMs =
    params.retryIntervalMs !== undefined ? params.retryIntervalMs : 300;
  const observerTimeoutMs =
    params.observerTimeoutMs !== undefined ? params.observerTimeoutMs : 8000;

  let attempts = 0;
  let isFinished = false;
  let retryTimer = null;

  // 资源清理
  const cleanup = () => {
    isFinished = true;
    if (observer) observer.disconnect();
    if (retryTimer) clearInterval(retryTimer);
  };

  const attemptLogin = () => {
    if (isFinished) return;

    // 检查是否已在后台
    if (
      document.getElementById("mainWindow") ||
      document.getElementById("urls")
    ) {
      cleanup();
      return;
    }

    const usernameInput = document.getElementById("username");
    const passwordInput = document.getElementById("password");
    const loginBtn = document.getElementById("loginButton");

    // 检查元素是否加载
    if (usernameInput && passwordInput && loginBtn) {
      if (usernameInput.value === "") {
        isFinished = true;
        cleanup();

        usernameInput.value = user;
        passwordInput.value = password;

        // 触发 input 事件以确保兼容性
        usernameInput.dispatchEvent(new Event("input", { bubbles: true }));
        passwordInput.dispatchEvent(new Event("input", { bubbles: true }));

        setTimeout(() => {
          loginBtn.click();
        }, 50);
      }
    }
  };

  // 1. 高频监听 (MutationObserver)
  const observer = new MutationObserver(() => {
    attemptLogin();
  });
  observer.observe(document.documentElement, {
    childList: true,
    subtree: true,
  });

  // 2. 定时重试兜底
  retryTimer = setInterval(() => {
    attempts++;
    if (attempts >= retryCountLimit) {
      cleanup();
      return;
    }
    attemptLogin();
  }, retryIntervalMs);

  // 3. 立即尝试
  attemptLogin();

  // 4. 总时长超时保护
  setTimeout(() => {
    if (!isFinished) {
      cleanup();
    }
  }, observerTimeoutMs);
})();
