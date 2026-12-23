module.exports = {
  docs: [
    {type: 'doc', id: 'index', label: '首頁'},
    {type: 'category', label: '認識這個測試', collapsed: false, items: [
      {type: 'doc', id: 'networks', label: '比較哪些網路'},
      {type: 'doc', id: 'method', label: '怎麼確保數字可信'},
    ]},
    {type: 'category', label: '測試規格', collapsed: false, items: [
      {type: 'doc', id: 'environment', label: '測試環境'},
      {type: 'doc', id: 'tests', label: '測試項目與工具'},
    ]},
    {type: 'category', label: '進度與發現', collapsed: false, items: [
      {type: 'doc', id: 'findings', label: '目前的發現'},
      {type: 'doc', id: 'roadmap', label: '進度與待驗證的假設'},
    ]},
  ],
};
