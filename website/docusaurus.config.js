const repo = 'https://github.com/braveantony/podman-network-performance-benchmark';

module.exports = {
  title: 'Podman 網路效能測試',
  tagline: '不同 Podman 網路的頻寬、延遲與 CPU 成本',
  url: 'https://braveantony.github.io',
  baseUrl: '/podman-network-performance-benchmark/',
  trailingSlash: false,
  onBrokenLinks: 'throw',
  onBrokenAnchors: 'throw',
  markdown: {mermaid: true, format: 'detect', hooks: {onBrokenMarkdownLinks: 'throw'}},
  themes: ['@docusaurus/theme-mermaid'],
  clientModules: [require.resolve('./src/clientModules/mermaidZoom.js')],
  i18n: {defaultLocale: 'zh-Hant', locales: ['zh-Hant']},
  presets: [['classic', {
    docs: {routeBasePath: '/', sidebarPath: require.resolve('./sidebars.js')},
    blog: false,
    theme: {customCss: require.resolve('./src/css/custom.css')},
  }]],
  themeConfig: {
    navbar: {title: 'Podman 網路效能測試', items: [{href: repo, label: 'GitHub', position: 'right'}]},
    mermaid: {
      theme: {light: 'neutral', dark: 'dark'},
      options: {themeVariables: {fontSize: '18px'},
        flowchart: {useMaxWidth: true, nodeSpacing: 40, rankSpacing: 50, wrappingWidth: 400}},
    },
  },
};
