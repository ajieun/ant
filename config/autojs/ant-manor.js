/**
 * ============================================================================
 *  蚂蚁庄园 自动喂小鸡 —— AutoJs6 脚本（精简版）
 * ============================================================================
 *  运行环境:  AutoJs6 (org.autojs.autojs6)  +  支付宝 (com.eg.android.AlipayGphone)
 *  触发方式:  同 ant-forest.js（RunIntentActivity + path extra）
 *
 *  流程: 打开支付宝 → 蚂蚁庄园 → 领取饲料(如有) → 喂小鸡 → 返回
 *
 *  ⚠ 蚂蚁庄园的 UI 改动频繁，这里的文字选择器是"尽力而为"的。
 *    若某一步找不到控件，脚本会记日志并安全退出，不会乱点。
 * ============================================================================
 */

"auto"; // 自动启用无障碍服务

// ================================ 配置 ======================================
const CFG = {
    alipayPackage: "com.eg.android.AlipayGphone",

    waitShort: 2000,
    waitNormal: 4000,
    waitLong: 8000,
    waitEntry: 15000,

    // 每天最多喂几次（防止脚本死循环）
    maxFeedTimes: 3,
};

const W = device.width;
const H = device.height;
log("屏幕: " + W + "x" + H);

// ================================ 工具 ======================================
function hasTextOrDesc(str) {
    return textContains(str).exists() || descContains(str).exists();
}

function waitFor(str, timeout) {
    timeout = timeout || CFG.waitNormal;
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
        if (hasTextOrDesc(str)) return true;
        sleep(300);
    }
    return false;
}

function clickText(str, timeout) {
    timeout = timeout || CFG.waitNormal;
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
        let el = textContains(str).findOne(300) || descContains(str).findOne(300);
        if (el) {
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
    log("未找到: " + str);
    return false;
}

/** 点击屏幕上的多个候选文字中的任意一个（谁先出现就点谁） */
function clickAny(candidates, timeout) {
    const deadline = Date.now() + (timeout || CFG.waitNormal);
    while (Date.now() < deadline) {
        for (let i = 0; i < candidates.length; i++) {
            let el = textContains(candidates[i]).findOne(200) || descContains(candidates[i]).findOne(200);
            if (el) {
                let p = el;
                for (let j = 0; j < 5 && p; j++) {
                    if (p.clickable()) break;
                    p = p.parent();
                }
                let ok = p ? p.click() : el.click();
                if (ok) {
                    log("点击成功: " + candidates[i]);
                    return candidates[i];
                }
            }
        }
        sleep(300);
    }
    return null;
}

function openAlipay() {
    log("启动支付宝...");
    app.launchPackage(CFG.alipayPackage);
    sleep(CFG.waitNormal);
    const deadline = Date.now() + CFG.waitLong;
    while (Date.now() < deadline) {
        if (textContains("首页").exists() || textContains("支付宝").exists()) break;
        sleep(500);
    }
    sleep(CFG.waitShort);
}

function enterManor() {
    log("寻找蚂蚁庄园入口...");
    if (waitFor("蚂蚁庄园", CFG.waitEntry)) {
        if (clickText("蚂蚁庄园", CFG.waitShort)) {
            if (waitFor("小鸡", CFG.waitLong) || waitFor("饲料", CFG.waitLong)) {
                log("已进入蚂蚁庄园");
                return true;
            }
        }
    }
    log("进入蚂蚁庄园失败");
    return false;
}

/** 尝试领取免费饲料（按钮文案多种多样，命中即点） */
function claimFodder() {
    const hit = clickAny(["领取饲料", "领取", "收下", "好的"], CFG.waitShort);
    if (hit) {
        sleep(CFG.waitShort);
        // 可能还有二次弹窗
        clickAny(["知道了", "好的", "关闭"], 1500);
    }
}

/** 喂小鸡：找"喂小鸡/喂食"按钮，点 maxFeedTimes 次 */
function feedChicken() {
    let times = 0;
    while (times < CFG.maxFeedTimes) {
        const hit = clickAny(["喂小鸡", "喂食", "喂小鸡吃"], CFG.waitNormal);
        if (!hit) {
            log("没找到喂食按钮，可能已喂完 / 界面变了");
            break;
        }
        sleep(CFG.waitShort);
        times++;
        log("已喂第 " + times + " 次");

        // 喂完后可能弹"小鸡吃饱了"之类的提示，关掉
        clickAny(["知道了", "好的", "关闭", "确定"], 1200);
        sleep(CFG.waitShort);
    }
    log("喂小鸡结束，共喂 " + times + " 次");
}

// ================================= 主流程 ==================================
function main() {
    try {
        openAlipay();

        if (!enterManor()) {
            log("未能进入蚂蚁庄园，退出");
            return;
        }

        claimFodder();
        feedChicken();

        for (let i = 0; i < 4; i++) back();
        log("蚂蚁庄园任务结束");
    } catch (e) {
        log("脚本异常: " + e);
    }
}

main();
