'use strict';

function escapeXml(value) {
  return String(value == null ? '' : value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function cdata(value) {
  return '<![CDATA[' + String(value == null ? '' : value).replace(/]]>/g, ']]]]><![CDATA[>') + ']]>';
}

function toDate(value) {
  if (!value) return new Date();
  if (typeof value.toDate === 'function') return value.toDate();
  return new Date(value);
}

hexo.extend.generator.register('chan-feed', function (locals) {
  const config = hexo.config;
  const base = String(config.url || '').replace(/\/+$/, '');
  const siteTitle = config.title || '';
  const siteDesc = config.description || '';
  const siteAuthor = config.author || siteTitle;
  const language = config.language || 'zh-CN';

  function absoluteUrl(path) {
    return base + '/' + encodeURI(String(path || '').replace(/^\/+/, ''));
  }

  const posts = locals.posts.toArray().slice().sort(function (a, b) {
    return toDate(b.date) - toDate(a.date);
  }).slice(0, 20);

  const now = new Date();

  const rssItems = posts.map(function (post) {
    const link = absoluteUrl(post.path);
    const pubDate = toDate(post.date).toUTCString();
    const categories = []
      .concat(post.categories ? post.categories.toArray() : [])
      .concat(post.tags ? post.tags.toArray() : [])
      .map(function (item) {
        return '      <category>' + escapeXml(item.name) + '</category>';
      })
      .join('\n');

    return [
      '    <item>',
      '      <title>' + escapeXml(post.title) + '</title>',
      '      <link>' + escapeXml(link) + '</link>',
      '      <guid isPermaLink="true">' + escapeXml(link) + '</guid>',
      '      <pubDate>' + pubDate + '</pubDate>',
      '      <description>' + cdata(post.excerpt || post.content || '') + '</description>',
      '      <content:encoded>' + cdata(post.content || '') + '</content:encoded>',
      categories,
      '    </item>'
    ].filter(Boolean).join('\n');
  }).join('\n');

  const rss = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/">',
    '  <channel>',
    '    <title>' + escapeXml(siteTitle) + '</title>',
    '    <link>' + escapeXml(base + '/') + '</link>',
    '    <description>' + escapeXml(siteDesc) + '</description>',
    '    <language>' + escapeXml(language) + '</language>',
    '    <lastBuildDate>' + now.toUTCString() + '</lastBuildDate>',
    '    <atom:link href="' + escapeXml(base + '/rss.xml') + '" rel="self" type="application/rss+xml"/>',
    rssItems,
    '  </channel>',
    '</rss>',
    ''
  ].join('\n');

  const atomEntries = posts.map(function (post) {
    const link = absoluteUrl(post.path);
    const published = toDate(post.date).toISOString();
    const updated = toDate(post.updated || post.date).toISOString();
    const tags = []
      .concat(post.categories ? post.categories.toArray() : [])
      .concat(post.tags ? post.tags.toArray() : [])
      .map(function (item) {
        return '    <category term="' + escapeXml(item.name) + '"/>';
      })
      .join('\n');

    return [
      '  <entry>',
      '    <title>' + escapeXml(post.title) + '</title>',
      '    <link href="' + escapeXml(link) + '" rel="alternate" type="text/html"/>',
      '    <id>' + escapeXml(link) + '</id>',
      '    <published>' + published + '</published>',
      '    <updated>' + updated + '</updated>',
      '    <author><name>' + escapeXml(siteAuthor) + '</name></author>',
      tags,
      '    <content type="html">' + escapeXml(post.content || '') + '</content>',
      '  </entry>'
    ].filter(Boolean).join('\n');
  }).join('\n');

  const latestUpdated = posts.length
    ? toDate(posts[0].updated || posts[0].date).toISOString()
    : now.toISOString();

  const atom = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<feed xmlns="http://www.w3.org/2005/Atom">',
    '  <title>' + escapeXml(siteTitle) + '</title>',
    '  <subtitle>' + escapeXml(siteDesc) + '</subtitle>',
    '  <link href="' + escapeXml(base + '/atom.xml') + '" rel="self" type="application/atom+xml"/>',
    '  <link href="' + escapeXml(base + '/') + '" rel="alternate" type="text/html"/>',
    '  <id>' + escapeXml(base + '/') + '</id>',
    '  <updated>' + latestUpdated + '</updated>',
    '  <author><name>' + escapeXml(siteAuthor) + '</name></author>',
    atomEntries,
    '</feed>',
    ''
  ].join('\n');

  return [
    { path: 'rss.xml', data: rss },
    { path: 'atom.xml', data: atom }
  ];
});
