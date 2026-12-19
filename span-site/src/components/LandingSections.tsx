import React, { useState } from 'react';
import {
  ChevronDown,
  Download,
  ExternalLink,
  Monitor,
  ShieldCheck,
  Terminal,
} from 'lucide-react';
import { RiCLogo } from './RiCLogo';
import { useLang } from '../context/LangContext';
import {
  REPO_BASE,
  REPO_BUILD_SOURCE,
  REPO_ISSUES,
  REPO_LICENSE,
  REPO_RELEASES,
  REPO_RELEASES_LATEST,
} from '../data/links';

const FAQ_ITEMS = [
  {
    qZh: '如何获取 RiC.app？',
    qEn: 'How do I get RiC.app?',
    aZh: '两条路径：从 GitHub Releases 下载最新 .dmg / .zip 安装包（内含 RiC.app，Apple Silicon / arm64），或按 README 说明用 Xcode 从源码构建。当前 v0.3.0 的产物名为 RiC.app；旧版本（v0.1.0 及更早）安装包仍以旧名 LexiContext 发布。',
    aEn: 'Download the latest .dmg / .zip installer from GitHub Releases (it contains RiC.app for Apple Silicon / arm64), or build from source with Xcode following the README. The current v0.3.0 build is RiC.app; older installers (v0.1.0 and earlier) still use the former name LexiContext.',
  },
  {
    qZh: '支持哪些 macOS 版本？',
    qEn: 'Which macOS versions are supported?',
    aZh: 'RiC（Recall in Context）面向 macOS 14（Sonoma）及以上版本。从源码构建需要 Xcode 和 macOS 26 或更新的 SDK。',
    aEn: 'RiC (Recall in Context) targets macOS 14 (Sonoma) and later. Building from source requires Xcode and the macOS 26 SDK or newer.',
  },
  {
    qZh: '默认快捷键和辅助功能权限是什么？',
    qEn: 'What are the shortcuts and Accessibility requirement?',
    aZh: '⌘⇧L 捕获选中文本，⌘⇧E 打开学习窗口。全局划词需要读取其他应用中的选中文本，首次使用请在「系统设置 → 隐私与安全性 → 辅助功能」中授权；未授权时 ⌘⇧L 仍可走模拟复制并还原剪贴板的降级路径，但单纯复制文本不会触发收录。',
    aEn: '⌘⇧L captures the selected text and ⌘⇧E opens the learning window. Global capture needs to read selections from other apps, so grant Accessibility access in System Settings → Privacy & Security → Accessibility on first launch. Without it, ⌘⇧L can still fall back to a transient copy-and-restore; plain copies never trigger capture.',
  },
  {
    qZh: '没有网络可以使用吗？',
    qEn: 'Can I use it offline?',
    aZh: '核心捕获、本地词库匹配与 FSRS 复习无需网络。可选 AI 释义和拆词需要访问你配置的服务端。',
    aEn: 'Core capture, local lexicon matching and FSRS review work offline. Optional AI enrichment needs access to your configured endpoint.',
  },
  {
    qZh: 'RiC 和 Maccy 是什么关系？',
    qEn: 'What is the relationship with Maccy?',
    aZh: 'RiC（Recall in Context，原名 LexiContext）是当前 v0.3.0 的品牌名称，构建产物为 RiC.app。仓库包含两个独立的 macOS 菜单栏应用源码：RiC 用于情境词汇学习；原版 Maccy 用于剪贴板历史管理。两者可分别构建启动，数据和设置独立。Maccy 是独立上游项目，本网站不是 Maccy 官方网站。',
    aEn: 'RiC (Recall in Context, formerly LexiContext) is the brand for the current v0.3.0 release, which builds as RiC.app. The repository contains source for two independent macOS menu bar apps: RiC for contextual vocabulary learning, and original Maccy for clipboard history. Maccy is an independent upstream project; this is not its official website.',
  },
  {
    qZh: '当前下载包是否已经通过 Apple 公证？',
    qEn: 'Is the current download notarized by Apple?',
    aZh: '安装包的签名与公证状态请以对应版本的 Release 说明为准。下载和运行时可能遇到 macOS Gatekeeper 提示；旧版本（v0.1.0 及更早）安装包仍以 LexiContext 名称发布。',
    aEn: 'Check the release notes for the signing and notarization status of each installer. Gatekeeper warnings may appear when downloading or running; older installers (v0.1.0 and earlier) were published under the former LexiContext name.',
  },
  {
    qZh: '应用内更新会校验下载的安装包吗？',
    qEn: 'How does in-app update verify downloads?',
    aZh: '会。手动检查或开启可选的自动检查（默认关闭）后，RiC 按 GitHub Release 公布的 SHA-256 摘要校验安装包，解压后的 app 还必须通过 macOS 代码签名校验才会原子替换当前版本，并支持回滚。安装目录不可写时转为手动下载，不请求管理员密码。',
    aEn: 'Yes. After a manual check or if you enable optional automatic checks (off by default), RiC verifies the archive against the SHA-256 digest published on GitHub, then requires the extracted app to pass macOS code-signature validation before an atomic replace with rollback. If the install folder is not writable, it offers a manual download instead of asking for an administrator password.',
  },
];

export const FaqSection: React.FC = () => {
  const { lang, t } = useLang();
  const [open, setOpen] = useState<number | null>(0);

  return (
    <section className="section faq" id="faq">
      <div className="container faq-grid">
        <div className="faq-intro">
          <p className="eyebrow">{t('常见问题', 'GOOD TO KNOW')}</p>
          <h2>
            {lang === 'zh' ? <>开始之前，<br /><em>你可能想知道。</em></> : <>Before you<br /><em>get started.</em></>}
          </h2>
          <p className="section-lead">
            {t('关于系统权限、离线使用与当前版本的说明。', 'A few notes on permissions, offline use and the current release.')}
          </p>
        </div>
        <div className="faq-list">
          {FAQ_ITEMS.map((item, idx) => {
            const isOpen = open === idx;
            return (
              <div className="faq-item" key={idx}>
                <h3>
                  <button
                    id={`faq-trigger-${idx}`}
                    type="button"
                    className="faq-trigger"
                    aria-expanded={isOpen}
                    aria-controls={`faq-panel-${idx}`}
                    onClick={() => setOpen(isOpen ? null : idx)}
                  >
                    <span>{lang === 'zh' ? item.qZh : item.qEn}</span>
                    <ChevronDown size={18} aria-hidden="true" className={isOpen ? 'rotated' : ''} />
                  </button>
                </h3>
                <div
                  id={`faq-panel-${idx}`}
                  className="faq-answer"
                  role="region"
                  aria-labelledby={`faq-trigger-${idx}`}
                  hidden={!isOpen}
                >
                  {lang === 'zh' ? item.aZh : item.aEn}
                </div>
              </div>
            );
          })}
        </div>
      </div>
    </section>
  );
};

export const DownloadAndFooter: React.FC = () => {
  const { lang, t } = useLang();

  return (
    <>
      <section className="download" id="download">
        <div className="container">
          <div className="download-panel">
            <div className="download-copy">
              <p className="eyebrow">{t('开始使用', 'GET STARTED')}</p>
              <h2>
                {lang === 'zh' ? (
                  <>从下一次阅读开始，<br /><em>留下值得记住的词。</em></>
                ) : (
                  <>Start with your next read.<br /><em>Keep what matters.</em></>
                )}
              </h2>
              <p className="section-lead">
                {t(
                  '下载安装包即可使用，或按 README 用 Xcode 从源码构建。 RiC 是独立开源项目，采用 MIT 许可。',
                  'Download a ready-to-run installer, or build from source with Xcode. RiC is an independent open-source project under the MIT license.'
                )}
              </p>
              <div className="download-actions">
                <a className="btn btn-primary" href={REPO_RELEASES_LATEST} target="_blank" rel="noopener noreferrer">
                  <Download size={16} aria-hidden="true" />
                  <span>{t('下载安装包 (DMG / ZIP)', 'Download installer (DMG / ZIP)')}</span>
                </a>
                <a className="btn btn-quiet" href={REPO_BUILD_SOURCE} target="_blank" rel="noopener noreferrer">
                  <Terminal size={15} aria-hidden="true" />
                  <span>{t('从源码构建', 'Build from source')}</span>
                  <ExternalLink size={13} aria-hidden="true" />
                </a>
              </div>
            </div>

            <div className="download-details">
              <div className="detail-item">
                <span className="detail-icon"><Monitor size={17} aria-hidden="true" /></span>
                <div>
                  <h3>{t('系统要求', 'System requirements')}</h3>
                  <p>{t('macOS 14（Sonoma）及以上（预构建安装包面向 Apple Silicon / arm64；Intel Mac 请按 README 从源码构建）。从源码构建需要 Xcode 与 macOS 26 SDK 或更新版本。', 'macOS 14 (Sonoma) or later (prebuilt releases target Apple Silicon / arm64; Intel Macs can build from source following the README). Building from source needs Xcode and the macOS 26 SDK or newer.')}</p>
                </div>
              </div>
              <div className="detail-item">
                <span className="detail-icon"><ShieldCheck size={17} aria-hidden="true" /></span>
                <div>
                  <h3>{t('安装与校验', 'Install & verify')}</h3>
                  <p>
                    {t('当前 v0.3.0 预构建产物为 RiC.app（DMG / ZIP 仅包含 RiC.app）。Release 附带 SHA256SUMS.txt，可在下载目录运行 shasum -a 256 -c SHA256SUMS.txt 校验；安装包使用固定自签证书（非 Apple 公证），首次打开指引见 Release 说明。', 'The v0.3.0 prebuilt release packages RiC.app (both DMG and ZIP contain RiC.app only). Releases include SHA256SUMS.txt — run shasum -a 256 -c SHA256SUMS.txt in the download folder. Builds use a stable self-signed certificate (not Apple notarized); see release notes for first-launch steps.')}
                  </p>
                </div>
              </div>
              <div className="detail-item">
                <span className="detail-icon"><ExternalLink size={17} aria-hidden="true" /></span>
                <div>
                  <h3>{t('开源与反馈', 'Open source & feedback')}</h3>
                  <p>
                    {t('代码采用 MIT 许可，问题与建议可提交到 GitHub Issues。', 'The code is MIT licensed. Questions and suggestions are welcome on GitHub Issues.')}{' '}
                    <a className="inline-link" href={REPO_ISSUES} target="_blank" rel="noopener noreferrer">Issues ↗</a>
                    {' · '}
                    <a className="inline-link" href={REPO_LICENSE} target="_blank" rel="noopener noreferrer">MIT ↗</a>
                  </p>
                </div>
              </div>
              <div className="detail-item">
                <span className="detail-icon"><Download size={17} aria-hidden="true" /></span>
                <div>
                  <h3>{t('首次启动', 'First launch')}</h3>
                  <p>{t('⌘⇧L 捕获选中文本，⌘⇧E 打开学习窗口。首次使用请按提示授予 macOS 辅助功能权限。', '⌘⇧L captures the selection and ⌘⇧E opens the learning window. Grant macOS Accessibility permission on first launch when prompted.')}</p>
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>

      <footer className="site-footer">
        <div className="container footer-inner">
          <a className="brand" href="#top">
            <span className="brand-mark" aria-hidden="true"><RiCLogo size={30} /></span>
            <span className="brand-word">RiC</span>
          </a>
          <nav className="footer-links" aria-label={t('页脚链接', 'Footer links')}>
            <a href={REPO_BASE} target="_blank" rel="noopener noreferrer">GitHub</a>
            <a href={REPO_RELEASES} target="_blank" rel="noopener noreferrer">Releases</a>
            <a href={REPO_ISSUES} target="_blank" rel="noopener noreferrer">Issues</a>
            <a href={REPO_LICENSE} target="_blank" rel="noopener noreferrer">MIT License</a>
          </nav>
          <p className="footer-note">
            {t(
              'RiC（Recall in Context，原名 LexiContext）是独立开源项目，基于 Maccy 开发。原版 Maccy 为独立上游项目，本页面不代表 Maccy 官方。',
              'RiC (Recall in Context, formerly LexiContext) is an independent open-source project based on Maccy. Original Maccy is a separate upstream project; this page is not its official website.'
            )}
            <span>© {new Date().getFullYear()} RiC</span>
          </p>
        </div>
      </footer>
    </>
  );
};
