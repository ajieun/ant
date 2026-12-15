/**
 * ============================================================================
 *  蚂蚁森林 自动收能量 —— AutoJs6 脚本（精简版）
 * ============================================================================
 *  运行环境:  AutoJs6 (org.autojs.autojs6)  +  支付宝 (com.eg.android.AlipayGphone)
 *  触发方式:  adb shell am start -n org.autojs.autojs6/...RunIntentActivity --es path ...
 *
 *  流程: 打开支付宝 → 蚂蚁森林 → 收自己能量 → 排行榜 → 逐个收好友能量 → 返回
 *
 *  ⚠ 支付宝的 UI 会变。如果某一步找不到控件，脚本会记录日志并安全退出——
 *    不会乱点。请查看 logs 或在 AutoJs6 里看控制台输出后调整下面的 SELECTOR。
 * ============================================================================
 */

"auto"; // 让 AutoJs6 自动启用无障碍服务（需要在系统里授予 AutoJs6 无障碍权限）

// ================================ 配置 ======================================
const CFG = {
    alipayPackage: "com.eg.android.AlipayGphone",

    // 每步等待时间（毫秒）。容器是软件渲染，比真机慢，所以留得比较宽。
    waitShort: 2000,
    waitNormal: 4000,
    waitLong: 8000,
    waitEntry: 20000,       // 等"蚂蚁森林"入口出现

    // 自己能量所在区域（按屏幕比例），脚本会在这个矩形里按网格点击
    energyArea: { x0: 0.185, x1: 0.815, y0: 0.256, y1: 0.376 },
    gridStep: 80,           // 网格步长 px

    maxFriendPages: 15,     // 排行榜最多往下翻多少屏
    maxFriends: 30,         // 最多收多少个好友
};

const W = device.width;
const H = device.height;
log("屏幕: " + W + "x" + H + "  支付宝: " + CFG.alipayPackage);

// ============================== 工具函数 ====================================
function hasTextOrDesc(str) {
    return textContains(str).exists() || descContains(str).exists();
}

/** 等某个文字/描述出现，返回是否出现 */
function waitFor(str, timeout) {
    timeout = timeout || CFG.waitNormal;
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
        if (hasTextOrDesc(str)) return true;
        sleep(300);
    }
    return false;
}

/** 点击文字或描述匹配的控件（找到第一个可点的父节点） */
function clickText(str, timeout) {
    timeout = timeout || CFG.waitNormal;
    const deadline = Date.now() + timeout;

    while (Date.now() < deadline) {
        let el = textContains(str).findOne(300) || descContains(str).findOne(300);
        if (el) {
            // 往上找可点击的父节点
            let p = el;
            for (let i = 0; i < 5 && p; i++) {
                if (p.clickable()) break;
                p = p.parent();
            }
            let ok = p ? p.click() : el.click();
            if (ok) {
                log("点击成功: " + str);
                return true;
            }
        }
        sleep(300);
    }
    log("点击失败（未找到）: " + str);
    return false;
}

/** 在当前页面网格点击，把可见的能量都收了 */
function gridClickArea(area) {
    const step = CFG.gridStep;
    for (let y = Math.floor(H * area.y0); y < H * area.y1; y += step) {
        for (let x = Math.floor(W * area.x0); x < W * area.x1; x += step) {
            click(x, y);
            sleep(60);
        }
    }
}

/** 打开支付宝 */
function openAlipay() {
    log("启动支付宝...");
    app.launchPackage(CFG.alipayPackage);
    sleep(CFG.waitNormal);
    // 等一下，直到不是白屏（出现任意文字即可）
    const deadline = Date.now() + CFG.waitLong;
    while (Date.now() < deadline) {
        if (textContains("首页").exists() || textContains("支付宝").exists()) break;
        sleep(500);
    }
    sleep(CFG.waitShort);
}

/** 回到支付宝首页 */
function gotoHome() {
    for (let i = 0; i < 4; i++) {
        if (textContains("首页").exists() || descContains("首页").exists()) return true;
        back();
        sleep(CFG.waitShort);
    }
    return textContains("首页").exists();
}

/** 从首页进入蚂蚁森林 */
function enterForest() {
    log("寻找蚂蚁森林入口...");
    if (waitFor("蚂蚁森林", CFG.waitEntry)) {
        if (clickText("蚂蚁森林", CFG.waitShort)) {
            // 等森林页面加载：出现"种树"/"能量"字样
            if (waitFor("种树", CFG.waitLong) || waitFor("能量", CFG.waitLong)) {
                log("已进入蚂蚁森林");
                return true;
            }
        }
    }

    // 找不到入口 → 用搜索兜底
    log("首页未找到入口，尝试搜索...");
    if (clickText("搜索", CFG.waitShort)) {
        sleep(CFG.waitShort);
        let input = className("EditText").findOne(5000);
        if (input) {
            input.setText("蚂蚁森林");
            sleep(1000);
            // 回车或点搜索按钮
            let searchBtn = text("搜索").findOne(3000);
            if (searchBtn) searchBtn.click();
            sleep(CFG.waitNormal);
            if (clickText("蚂蚁森林", CFG.waitNormal)) {
                if (waitFor("种树", CFG.waitLong) || waitFor("能量", CFG.waitLong)) {
                    log("通过搜索进入蚂蚁森林");
                    return true;
                }
            }
        }
    }
    log("进入蚂蚁森林失败");
    return false;
}

/** 收自己的能量 */
function collectOwnEnergy() {
    log("收自己的能量...");
    gridClickArea(CFG.energyArea);
    sleep(CFG.waitShort);
    log("自己能量已扫一遍");
}

/** 进入排行榜（"查看更多好友"） */
function enterRank() {
    log("进入排行榜...");
    // 在蚂蚁森林主页，往上滑露出"查看更多好友"
    for (let i = 0; i < 3; i++) {
        swipe(W * 0.5, H * 0.8, W * 0.5, H * 0.2, 600);
        sleep(CFG.waitShort);
        if (hasTextOrDesc("查看更多好友")) break;
    }
    if (clickText("查看更多好友", CFG.waitNormal)) {
        sleep(CFG.waitNormal);
        log("已进入排行榜");
        return true;
    }
    log("进入排行榜失败");
    return false;
}

/**
 * 在排行榜里找"可收取"的好友。
 * 返回: 找到则返回点击坐标 {x, y}, 否则 null。
 *
 * 方案 A（首选）: 无障碍节点里找"可收取/可收"之类的描述
 * 方案 B（兜底）: 截图 + 颜色识别（社区脚本的做法，颜色值来自公开脚本）
 */
function findCollectableFriend() {
    // --- 方案 A: 节点描述 ---
    let el = descContains("可收").findOne(200) || textContains("可收").findOne(200);
    if (el) {
        let b = el.bounds();
        if (b.width() > 0) return { x: b.centerX(), y: b.centerY() };
    }

    // --- 方案 B: 截图颜色识别 ---
    try {
        if (typeof requestScreenCapture === "function") {
            if (!requestScreenCapture()) {
                log("截图权限被拒绝，跳过图像识别");
                return null;
            }
            let img = captureScreen();
            if (img) {
                // 社区脚本里"可收取"小手图标的特征色: 白底 + 上下两个绿色点
                let p = images.findMultiColors(img, "#ffffff", [
                    [0, -35, "#1da06d"],
                    [0, 23, "#1da06d"]
                ], { region: [W * 0.85, H * 0.1, W * 0.15, H * 0.8] });
                if (p) return p;
            }
        }
    } catch (e) {
        log("图像识别异常: " + e);
    }
    return null;
}

/** 在排行榜里循环翻页找好友，逐个进去收 */
function collectFriends() {
    log("开始收好友能量...");
    let collected = 0;

    for (let page = 0; page < CFG.maxFriendPages; page++) {
        let pt = findCollectableFriend();

        if (!pt) {
            // 当前页没找到 → 往下翻一页
            swipe(W * 0.5, H * 0.7, W * 0.5, H * 0.1, 500);
            sleep(CFG.waitShort);
            pt = findCollectableFriend();
            if (!pt) {
                log("连续翻页未找到可收取好友，停止");
                break;
            }
        }

        log("发现可收取好友，点击进入...");
        click(pt.x, pt.y + 20);
        sleep(CFG.waitNormal);

        // 等好友页面加载
        if (!waitFor("你收取TA", CFG.waitLong) && !waitFor("收取", CFG.waitLong)) {
            log("未进入好友能量页，返回");
            back();
            sleep(CFG.waitShort);
            continue;
        }

        // 收好友能量
        gridClickArea(CFG.energyArea);
        sleep(CFG.waitShort);
        collected++;

        // 返回排行榜
        back();
        sleep(CFG.waitShort);

        if (collected >= CFG.maxFriends) {
            log("已收取 " + collected + " 个好友，达到上限，停止");
            break;
        }
    }
    log("好友能量收集完成，共 " + collected + " 个");
}

// ================================= 主流程 ==================================
function main() {
    try {
        openAlipay();

        if (!gotoHome()) {
            log("无法回到首页，退出");
            return;
        }

        if (!enterForest()) {
            log("未能进入蚂蚁森林，退出");
            return;
        }

        collectOwnEnergy();
        sleep(CFG.waitShort);

        if (enterRank()) {
            collectFriends();
        }

        // 收尾: 返回支付宝首页
        for (let i = 0; i < 5; i++) back();
        log("蚂蚁森林任务结束");
    } catch (e) {
        log("脚本异常: " + e);
    }
}

main();
