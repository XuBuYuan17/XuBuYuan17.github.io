(function () {
  'use strict';

  var root = document.documentElement;

  // 深浅色主题切换
  var themeMeta = document.querySelector('meta[name="theme-color"]');
  function syncThemeColor() {
    if (!themeMeta) return;
    themeMeta.setAttribute('content', root.getAttribute('data-theme') === 'dark' ? '#14171b' : '#f5f4ef');
  }
  syncThemeColor();
  document.querySelectorAll('.theme-toggle, .mobile-theme-toggle').forEach(function (btn) {
    btn.addEventListener('click', function () {
      var next = root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
      root.setAttribute('data-theme', next);
      syncThemeColor();
      try {
        localStorage.setItem('chan-theme', next);
      } catch (e) {}
    });
  });

  // 侧边栏折叠 / 展开
  var sidebar = document.querySelector('.sidebar');
  var sidebarToggle = document.querySelector('.sidebar-toggle');
  var avatarFab = document.querySelector('.avatar-fab');

  function updateSidebarToggleUI() {
    var collapsed = root.classList.contains('sidebar-collapsed');
    if (avatarFab) {
      avatarFab.setAttribute('aria-expanded', String(!collapsed));
      avatarFab.setAttribute('aria-label', collapsed ? '展开侧栏' : '收起侧栏');
      avatarFab.title = collapsed ? '点击头像展开侧栏' : '点击头像收起侧栏';
    }
  }

  function setCollapsed(collapsed) {
    root.classList.toggle('sidebar-collapsed', collapsed);
    try {
      localStorage.setItem('chan-sidebar-collapsed', collapsed ? '1' : '0');
    } catch (e) {}
    updateSidebarToggleUI();
  }

  if (avatarFab) {
    avatarFab.addEventListener('click', function () {
      setCollapsed(!root.classList.contains('sidebar-collapsed'));
    });
    updateSidebarToggleUI();
  }

  // 移动端侧栏里的头像只负责关闭抽屉
  document.querySelectorAll('.avatar-toggle').forEach(function (btn) {
    btn.addEventListener('click', function () {
      if (sidebar) sidebar.classList.remove('in');
    });
  });

  // 移动端侧边栏
  if (sidebar && sidebarToggle) {
    sidebarToggle.addEventListener('click', function (e) {
      e.stopPropagation();
      sidebar.classList.toggle('in');
    });
    document.addEventListener('click', function (e) {
      if (sidebar.classList.contains('in') && !sidebar.contains(e.target) && !sidebarToggle.contains(e.target)) {
        sidebar.classList.remove('in');
      }
    });
  }

  // 当前页面导航高亮
  var currentPath = location.pathname.replace(/index\.html$/, '');
  document.querySelectorAll('.sidebar .nav a').forEach(function (link) {
    var linkPath = link.pathname.replace(/index\.html$/, '');
    if (linkPath === currentPath) link.classList.add('active');
  });

  // 位于分类 / 标签 / 归档子页时自动展开侧栏对应分组
  var sectionLists = {
    categories: 'category-list',
    tags: 'tag-list',
    archives: 'archive-list'
  };
  Object.keys(sectionLists).forEach(function (section) {
    if (currentPath.indexOf('/' + section + '/') !== 0) return;
    var list = document.querySelector('.sidebar .' + sectionLists[section]);
    if (!list) return;
    list.classList.add('open');
    var toggle = list.previousElementSibling && list.previousElementSibling.querySelector('.nav-toggle');
    if (toggle) {
      toggle.classList.add('open');
      toggle.setAttribute('aria-expanded', 'true');
    }
  });

  // 分类 / 标签 / 归档折叠
  document.querySelectorAll('.nav-toggle').forEach(function (el) {
    el.addEventListener('click', function (e) {
      e.preventDefault();
      var item = el.closest('li');
      var list = item ? item.querySelector('.category-list, .tag-list, .archive-list') : null;
      var willOpen = !el.classList.contains('open');
      el.classList.toggle('open', willOpen);
      el.setAttribute('aria-expanded', String(willOpen));
      if (list) list.classList.toggle('open', willOpen);
    });
  });

  // 本地搜索（数据来自 hexo-generator-search 的 search.xml）
  var input = document.getElementById('local-search-input');
  var results = document.getElementById('local-search-results');
  if (input && results) {
    var searchUrl = input.getAttribute('data-url') || '/search.xml';
    var posts = null;
    var loading = false;
    var queue = [];

    function loadEntries(callback) {
      if (posts) return callback(null, posts);
      queue.push(callback);
      if (loading) return;
      loading = true;
      fetch(searchUrl)
        .then(function (res) {
          if (!res.ok) throw new Error('HTTP ' + res.status);
          return res.text();
        })
        .then(function (text) {
          var doc = new DOMParser().parseFromString(text, 'application/xml');
          posts = Array.prototype.map.call(doc.querySelectorAll('entry'), function (entry) {
            var titleEl = entry.querySelector('title');
            var urlEl = entry.querySelector('url') || entry.querySelector('link');
            var contentEl = entry.querySelector('content');
            var url = urlEl ? (urlEl.textContent || urlEl.getAttribute('href') || '') : '';
            var content = contentEl ? contentEl.textContent : '';
            var plain = document.createElement('div');
            plain.innerHTML = content;
            return {
              title: titleEl ? titleEl.textContent : '',
              url: (url || '').trim(),
              text: (plain.textContent || '').replace(/\s+/g, ' ').trim()
            };
          });
          loading = false;
          var callbacks = queue.splice(0);
          callbacks.forEach(function (cb) { cb(null, posts); });
        })
        .catch(function (err) {
          loading = false;
          var callbacks = queue.splice(0);
          callbacks.forEach(function (cb) { cb(err); });
        });
    }

    function makeSnippet(text, keyword) {
      var lower = text.toLowerCase();
      var index = lower.indexOf(keyword);
      if (index < 0) return text.slice(0, 80) + (text.length > 80 ? '…' : '');
      var start = Math.max(0, index - 28);
      var end = Math.min(text.length, index + keyword.length + 70);
      return (start > 0 ? '…' : '') + text.slice(start, end) + (end < text.length ? '…' : '');
    }

    function render(keyword) {
      var query = keyword.trim().toLowerCase();
      if (!query) {
        results.classList.remove('active');
        results.innerHTML = '';
        return;
      }
      loadEntries(function (err, entries) {
        results.innerHTML = '';
        results.classList.add('active');
        if (err) {
          var fail = document.createElement('div');
          fail.className = 'search-empty';
          fail.textContent = '搜索数据加载失败';
          results.appendChild(fail);
          return;
        }
        var hits = entries.filter(function (post) {
          return post.title.toLowerCase().indexOf(query) !== -1 || post.text.toLowerCase().indexOf(query) !== -1;
        }).slice(0, 8);
        if (!hits.length) {
          var empty = document.createElement('div');
          empty.className = 'search-empty';
          empty.textContent = '没有找到相关文章';
          results.appendChild(empty);
          return;
        }
        hits.forEach(function (post) {
          var a = document.createElement('a');
          a.className = 'search-result-item';
          a.href = post.url;
          var title = document.createElement('span');
          title.className = 'search-result-title';
          title.textContent = post.title;
          var snippet = document.createElement('span');
          snippet.className = 'search-result-snippet';
          snippet.textContent = makeSnippet(post.text, query);
          a.appendChild(title);
          a.appendChild(snippet);
          results.appendChild(a);
        });
      });
    }

    var timer = null;
    input.addEventListener('input', function () {
      clearTimeout(timer);
      var value = input.value;
      timer = setTimeout(function () { render(value); }, 180);
    });
    input.addEventListener('focus', function () {
      if (input.value.trim()) render(input.value);
    });
    input.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') {
        results.classList.remove('active');
        input.blur();
      }
    });

    var mobileSearchToggle = document.querySelector('.mobile-search-toggle');
    var topTools = document.querySelector('.top-tools');
    if (mobileSearchToggle && topTools) {
      mobileSearchToggle.addEventListener('click', function (e) {
        e.stopPropagation();
        topTools.classList.toggle('open');
        if (topTools.classList.contains('open')) input.focus();
      });
    }

    document.addEventListener('click', function (e) {
      if (e.target !== input && !results.contains(e.target)) {
        results.classList.remove('active');
      }
      if (topTools && topTools.classList.contains('open') &&
          !topTools.contains(e.target) && !(mobileSearchToggle && mobileSearchToggle.contains(e.target))) {
        topTools.classList.remove('open');
      }
    });
  }

  // 归档页横向时间线：按钮滚动、拖拽滚动、默认定位到最新
  var timelineScroll = document.querySelector('.timeline-scroll');
  if (timelineScroll) {
    var arrows = document.querySelectorAll('.timeline-arrow');

    var updateArrows = function () {
      arrows.forEach(function (btn) {
        var dir = parseInt(btn.getAttribute('data-dir'), 10);
        if (dir < 0) {
          btn.disabled = timelineScroll.scrollLeft <= 1;
        } else {
          btn.disabled = timelineScroll.scrollLeft + timelineScroll.clientWidth >= timelineScroll.scrollWidth - 1;
        }
      });
    };

    arrows.forEach(function (btn) {
      btn.addEventListener('click', function () {
        var dir = parseInt(btn.getAttribute('data-dir'), 10);
        timelineScroll.scrollBy({ left: dir * timelineScroll.clientWidth * 0.7, behavior: 'smooth' });
      });
    });

    timelineScroll.addEventListener('scroll', updateArrows, { passive: true });
    window.addEventListener('resize', updateArrows);

    var isDragging = false;
    var dragMoved = false;
    var dragStartX = 0;
    var dragStartLeft = 0;

    timelineScroll.addEventListener('mousedown', function (e) {
      isDragging = true;
      dragMoved = false;
      dragStartX = e.pageX;
      dragStartLeft = timelineScroll.scrollLeft;
      timelineScroll.classList.add('dragging');
    });

    window.addEventListener('mousemove', function (e) {
      if (!isDragging) return;
      var dx = e.pageX - dragStartX;
      if (Math.abs(dx) > 4) dragMoved = true;
      timelineScroll.scrollLeft = dragStartLeft - dx;
    });

    window.addEventListener('mouseup', function () {
      if (!isDragging) return;
      isDragging = false;
      timelineScroll.classList.remove('dragging');
    });

    timelineScroll.addEventListener('click', function (e) {
      if (dragMoved) {
        e.preventDefault();
        e.stopPropagation();
        dragMoved = false;
      }
    }, true);

    requestAnimationFrame(function () {
      timelineScroll.scrollLeft = timelineScroll.scrollWidth;
      updateArrows();
    });
  }

  // 站内链接跳转标记：下一页据此跳过入场仪式（不延迟导航本身）
  var prefersReduced = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  document.addEventListener('click', function (e) {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    var target = e.target;
    var link = target && target.closest ? target.closest('a[href]') : null;
    if (!link) return;
    if (link.target === '_blank' || link.hasAttribute('download')) return;
    var href = link.getAttribute('href');
    if (!href || href.charAt(0) === '#' || href.indexOf('javascript:') === 0) return;
    var url;
    try {
      url = new URL(link.href, location.href);
    } catch (err) {
      return;
    }
    if (url.origin !== location.origin) return;
    if (url.pathname === location.pathname && url.search === location.search) return;

    // 进入文章页时把列表里的标题设为共享过渡元素
    if (/^\/\d{4}\/\d{2}\/\d{2}\//.test(url.pathname)) {
      var card = link.closest('.post-list-item, .home-featured, .timeline-node');
      if (card) {
        var titleEl = card.querySelector('.article-header, .featured-title, .timeline-title');
        if (titleEl) titleEl.style.viewTransitionName = 'article-title';
      }
    }

    try {
      sessionStorage.setItem('chan-internal-nav', '1');
    } catch (err) {}
  }, true);

  window.addEventListener('pageshow', function () {
    root.classList.remove('intro-leaving');
  });

  // 文章页阅读进度与回到顶部
  var progressBar = document.querySelector('#reading-progress span');
  if (progressBar) {
    var mainScroll = document.querySelector('.main-content');
    var backToTop = document.getElementById('back-to-top');

    var updateProgress = function () {
      var desktop = window.innerWidth > 768;
      var top = desktop ? mainScroll.scrollTop : window.pageYOffset;
      var max = desktop
        ? mainScroll.scrollHeight - mainScroll.clientHeight
        : document.documentElement.scrollHeight - window.innerHeight;
      var pct = max > 0 ? Math.min(100, Math.max(0, (top / max) * 100)) : 0;
      progressBar.style.width = pct + '%';
      if (backToTop) backToTop.classList.toggle('visible', top > 320);
    };

    if (mainScroll) mainScroll.addEventListener('scroll', updateProgress, { passive: true });
    window.addEventListener('scroll', updateProgress, { passive: true });
    window.addEventListener('resize', updateProgress);
    updateProgress();

    if (backToTop) {
      backToTop.addEventListener('click', function () {
        if (window.innerWidth > 768 && mainScroll) {
          mainScroll.scrollTo({ top: 0, behavior: prefersReduced ? 'auto' : 'smooth' });
        } else {
          window.scrollTo({ top: 0, behavior: prefersReduced ? 'auto' : 'smooth' });
        }
      });
    }
  }

  // 代码块复制按钮
  document.querySelectorAll('.article-entry figure.highlight').forEach(function (figure) {
    var code = figure.querySelector('td.code pre') || figure.querySelector('pre');
    if (!code) return;
    var button = document.createElement('button');
    button.type = 'button';
    button.className = 'code-copy';
    button.textContent = '复制';
    button.setAttribute('aria-label', '复制代码');
    button.addEventListener('click', function (e) {
      e.stopPropagation();
      var text = code.innerText || code.textContent || '';
      var done = function () {
        button.textContent = '已复制';
        button.classList.add('copied');
        setTimeout(function () {
          button.textContent = '复制';
          button.classList.remove('copied');
        }, 1600);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(function () {});
      } else {
        var textarea = document.createElement('textarea');
        textarea.value = text;
        textarea.style.position = 'fixed';
        textarea.style.opacity = '0';
        document.body.appendChild(textarea);
        textarea.select();
        try {
          document.execCommand('copy');
          done();
        } catch (err) {}
        document.body.removeChild(textarea);
      }
    });
    figure.appendChild(button);
  });

  // 移动端默认收起文章目录
  if (window.innerWidth <= 768) {
    document.querySelectorAll('.article-toc[open]').forEach(function (details) {
      details.removeAttribute('open');
    });
  }

  // 装备页图片预览
  var lightbox = document.getElementById('equipment-lightbox');
  if (lightbox) {
    var lightboxImg = lightbox.querySelector('figure img');
    var lightboxCaption = lightbox.querySelector('figcaption');

    var closeLightbox = function () {
      lightbox.hidden = true;
      lightbox.setAttribute('aria-hidden', 'true');
      root.classList.remove('is-lightbox-open');
      lightboxImg.src = '';
    };

    var openLightbox = function (src, title, alt) {
      lightboxImg.src = src;
      lightboxImg.alt = alt || title || '';
      lightboxCaption.textContent = title || alt || '';
      lightbox.hidden = false;
      lightbox.setAttribute('aria-hidden', 'false');
      root.classList.add('is-lightbox-open');
      var closeBtn = lightbox.querySelector('.equipment-lightbox-close');
      if (closeBtn) closeBtn.focus();
    };

    document.querySelectorAll('.equipment-card .cover[data-lightbox]').forEach(function (cover) {
      cover.addEventListener('click', function () {
        var img = cover.querySelector('img');
        if (!img) return;
        openLightbox(img.currentSrc || img.src, cover.getAttribute('data-title') || img.getAttribute('data-title'), img.alt);
      });
    });

    lightbox.querySelectorAll('[data-close]').forEach(function (el) {
      el.addEventListener('click', closeLightbox);
    });

    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' && !lightbox.hidden) closeLightbox();
    });
  }

  // 首页公告：本地记忆已关闭公告 + 过期自动隐藏
  var announcementList = document.getElementById('announcement-list');
  if (announcementList) {
    var dismissedAnnouncements = [];
    try {
      dismissedAnnouncements = JSON.parse(localStorage.getItem('chan-announcements-dismissed') || '[]');
      if (!Array.isArray(dismissedAnnouncements)) dismissedAnnouncements = [];
    } catch (e) {
      dismissedAnnouncements = [];
    }

    var saveDismissedAnnouncements = function () {
      try {
        localStorage.setItem('chan-announcements-dismissed', JSON.stringify(dismissedAnnouncements));
      } catch (e) {}
    };

    var removeIfEmpty = function () {
      if (!announcementList.querySelector('.announcement')) announcementList.remove();
    };

    var now = new Date();
    announcementList.querySelectorAll('.announcement').forEach(function (item) {
      var id = item.getAttribute('data-announcement-id');
      var expires = item.getAttribute('data-expires');
      var expired = false;
      if (expires) {
        var expireDate = new Date(/^\d{4}-\d{2}-\d{2}$/.test(expires) ? expires + 'T23:59:59' : expires);
        expired = !isNaN(expireDate.getTime()) && now > expireDate;
      }
      if ((id && dismissedAnnouncements.indexOf(id) !== -1) || expired) {
        item.remove();
      }
    });
    removeIfEmpty();

    announcementList.querySelectorAll('.announcement-close').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var item = btn.closest('.announcement');
        if (!item) return;
        var id = item.getAttribute('data-announcement-id');
        if (id && dismissedAnnouncements.indexOf(id) === -1) {
          dismissedAnnouncements.push(id);
          saveDismissedAnnouncements();
        }
        item.classList.add('is-closing');
        setTimeout(function () {
          item.remove();
          removeIfEmpty();
        }, 220);
      });
    });
  }

  // 站名点击：同页时平滑回顶部，跨页交给浏览器默认跳转（站内丝滑过渡）
  document.querySelectorAll('.sidebar .title a, .mobile-header .title').forEach(function (link) {
    link.addEventListener('click', function (e) {
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      var url;
      try {
        url = new URL(link.href, location.href);
      } catch (err) {
        return;
      }
      if (url.origin !== location.origin) return;
      var current = location.pathname.replace(/index\.html$/, '');
      var target = url.pathname.replace(/index\.html$/, '');
      if (current !== target) return;
      e.preventDefault();
      if (window.innerWidth > 768) {
        var main = document.querySelector('.main-content');
        if (main) main.scrollTo({ top: 0, behavior: prefersReduced ? 'auto' : 'smooth' });
      } else {
        window.scrollTo({ top: 0, behavior: prefersReduced ? 'auto' : 'smooth' });
      }
    });
  });

  // 留白排版开幕：直接打开或刷新页面时播放
  if (root.classList.contains('intro-pending')) {
    var introDone = false;
    var introStart = Date.now();
    var leaveIntro = function () {
      if (introDone) return;
      introDone = true;
      root.classList.add('intro-leaving');
      setTimeout(function () {
        root.classList.remove('intro-pending');
        root.classList.remove('intro-leaving');
      }, 640);
    };
    var scheduleIntroLeave = function () {
      var wait = Math.max(0, 2200 - (Date.now() - introStart));
      setTimeout(leaveIntro, wait);
    };
    if (document.readyState === 'complete') {
      scheduleIntroLeave();
    } else {
      window.addEventListener('load', scheduleIntroLeave, { once: true });
    }
    setTimeout(leaveIntro, 4500);
  }

  // 文章页阅读增强
  var postArticle = document.querySelector('.post-article');
  if (postArticle) {
    // 标题锚点
    postArticle.querySelectorAll('.article-entry h2[id], .article-entry h3[id], .article-entry h4[id]').forEach(function (heading) {
      var anchor = document.createElement('a');
      anchor.className = 'heading-anchor';
      anchor.href = '#' + heading.id;
      anchor.textContent = '#';
      anchor.setAttribute('aria-label', '链接到本节');
      anchor.title = '复制本节链接';
      heading.appendChild(anchor);
    });

    // 代码块语言标记
    postArticle.querySelectorAll('.article-entry figure.highlight').forEach(function (figure) {
      var lang = '';
      figure.classList.forEach(function (cls) {
        if (cls !== 'highlight') lang = cls;
      });
      if (!lang) return;
      figure.classList.add('has-lang');
      var badge = document.createElement('span');
      badge.className = 'code-lang';
      badge.textContent = lang;
      figure.appendChild(badge);
    });

    // 目录滚动高亮
    var tocLinks = Array.prototype.slice.call(postArticle.querySelectorAll('.toc-body a[href^="#"]'));
    if (tocLinks.length) {
      var tocHeadingSelector = '.article-entry h2[id], .article-entry h3[id], .article-entry h4[id]';
      var tocHeadings = Array.prototype.slice.call(postArticle.querySelectorAll(tocHeadingSelector));
      var tocTicking = false;
      var updateTocActive = function () {
        tocTicking = false;
        var threshold = 118;
        var activeId = '';
        for (var i = 0; i < tocHeadings.length; i++) {
          if (tocHeadings[i].getBoundingClientRect().top <= threshold) activeId = tocHeadings[i].id;
          else break;
        }
        tocLinks.forEach(function (link) {
          var id = decodeURIComponent(link.getAttribute('href').slice(1));
          link.classList.toggle('active', id === activeId);
        });
      };
      var requestTocUpdate = function () {
        if (tocTicking) return;
        tocTicking = true;
        requestAnimationFrame(updateTocActive);
      };
      var mainScrollEl = document.querySelector('.main-content');
      if (mainScrollEl) mainScrollEl.addEventListener('scroll', requestTocUpdate, { passive: true });
      window.addEventListener('scroll', requestTocUpdate, { passive: true });
      window.addEventListener('resize', requestTocUpdate);
      updateTocActive();
    }

    // 正文字号切换
    var fontBtn = document.querySelector('.font-size-toggle');
    if (fontBtn) {
      var fontLabels = { sm: '小', md: '中', lg: '大' };
      var fontOrder = ['md', 'lg', 'sm'];
      var getFontMode = function () {
        var value = root.getAttribute('data-font');
        return (value === 'sm' || value === 'lg') ? value : 'md';
      };
      var updateFontLabel = function () {
        var label = fontLabels[getFontMode()];
        fontBtn.title = '正文字号：' + label + '（点击切换）';
        fontBtn.setAttribute('aria-label', '切换正文字号，当前' + label);
      };
      fontBtn.addEventListener('click', function () {
        var next = fontOrder[(fontOrder.indexOf(getFontMode()) + 1) % fontOrder.length];
        if (next === 'md') {
          root.removeAttribute('data-font');
        } else {
          root.setAttribute('data-font', next);
        }
        try {
          localStorage.setItem('chan-font', next);
        } catch (e) {}
        updateFontLabel();
      });
      updateFontLabel();
    }

    // 文章图片预览
    var articleLightbox = document.getElementById('article-lightbox');
    if (articleLightbox) {
      var articleLbImg = articleLightbox.querySelector('figure img');
      var articleLbCaption = articleLightbox.querySelector('figcaption');
      var closeArticleLightbox = function () {
        articleLightbox.hidden = true;
        articleLightbox.setAttribute('aria-hidden', 'true');
        root.classList.remove('is-lightbox-open');
        articleLbImg.src = '';
      };
      postArticle.querySelectorAll('.article-entry img').forEach(function (img) {
        if (img.closest('a') || img.closest('figure.highlight')) return;
        img.addEventListener('click', function () {
          articleLbImg.src = img.currentSrc || img.src;
          articleLbImg.alt = img.alt || '';
          articleLbCaption.textContent = img.alt || '';
          articleLightbox.hidden = false;
          articleLightbox.setAttribute('aria-hidden', 'false');
          root.classList.add('is-lightbox-open');
          var closeBtn = articleLightbox.querySelector('.article-lightbox-close');
          if (closeBtn) closeBtn.focus();
        });
      });
      articleLightbox.querySelectorAll('[data-close]').forEach(function (el) {
        el.addEventListener('click', closeArticleLightbox);
      });
      document.addEventListener('keydown', function (e) {
        if (e.key === 'Escape' && !articleLightbox.hidden) closeArticleLightbox();
      });
    }
  }

  // 订阅页复制 RSS / Atom 地址
  document.querySelectorAll('.subscribe-copy').forEach(function (btn) {
    btn.addEventListener('click', function () {
      var text = btn.getAttribute('data-copy') || '';
      var done = function () {
        btn.textContent = '已复制';
        btn.classList.add('copied');
        setTimeout(function () {
          btn.textContent = '复制链接';
          btn.classList.remove('copied');
        }, 1600);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(function () {});
      } else {
        var textarea = document.createElement('textarea');
        textarea.value = text;
        textarea.style.position = 'fixed';
        textarea.style.opacity = '0';
        document.body.appendChild(textarea);
        textarea.select();
        try {
          document.execCommand('copy');
          done();
        } catch (err) {}
        document.body.removeChild(textarea);
      }
    });
  });
})();
