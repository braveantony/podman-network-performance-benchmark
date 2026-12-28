module.exports = {
  docs: [
    {type: 'doc', id: 'index', label: '首頁'},
    {type: 'category', label: '測試結果', collapsed: false, items: [
      {type: 'doc', id: 'conclusions', label: '結論與建議'},
      {type: 'doc', id: 'results-local', label: '同一台主機'},
      {type: 'doc', id: 'results-cross', label: '兩台主機之間'},
      {type: 'doc', id: 'causes', label: '為什麼會有差距'},
      {type: 'doc', id: 'verify', label: '自己動手確認原因'},
    ]},
    {type: 'category', label: '認識這個測試', collapsed: false, items: [
      {type: 'doc', id: 'networks', label: '比較哪些網路'},
      {type: 'doc', id: 'tcp', label: 'TCP 怎麼控制速度'},
      {type: 'doc', id: 'method', label: '怎麼確保數字可信'},
    ]},
    {type: 'category', label: '測試規格', collapsed: false, items: [
      {type: 'doc', id: 'environment', label: '測試環境'},
      {type: 'doc', id: 'tests', label: '測試項目與工具'},
    ]},
    {type: 'category', label: '參考', collapsed: false, items: [
      {type: 'doc', id: 'findings', label: '設定時會遇到的事'},
      {type: 'doc', id: 'roadmap', label: '假設核對'},
    ]},
  ],
};
