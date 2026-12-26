'use strict';

const { unescapeHTML } = require('hexo-util');

hexo.extend.helper.register('plain_summary', function (post, length) {
  const source = post.excerpt || post.content || '';
  const text = unescapeHTML(source.replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ').trim();
  const max = length || 150;
  return text.length > max ? text.slice(0, max) + '…' : text;
});
