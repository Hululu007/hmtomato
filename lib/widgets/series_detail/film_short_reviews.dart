import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/review_aggregate.dart';
import 'moyi_detail_theme.dart';

/// 详情页短评区（2026-12-09 Momomo79 新学批3）：JavDB 网页
/// / JavLibrary / 站内评论三源聚合去重后的短评列表，来源
/// 角标区分。加载中不占位、拿不到整区隐藏（不编造、不留
/// 空白块），与剧照区同口径。
class FilmShortReviewsSection extends StatefulWidget {
  const FilmShortReviewsSection({
    super.key,
    required this.code,
    this.siteExtra = const {},
    this.loader,
  });

  /// 番号；为空整区不画（调用方已守卫，这里再兜一层）。
  final String code;

  /// 站详情原字段（站内评论来源）。
  final Map<String, String> siteExtra;

  /// 测试注入缝；为空走共享聚合服务。
  final Future<List<ShortReview>> Function(String code)? loader;

  @override
  State<FilmShortReviewsSection> createState() =>
      _FilmShortReviewsSectionState();
}

class _FilmShortReviewsSectionState extends State<FilmShortReviewsSection> {
  List<ShortReview> _reviews = const [];
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(FilmShortReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code) unawaited(_load());
  }

  Future<void> _load() async {
    final code = widget.code.trim();
    if (code.isEmpty) return;
    final generation = ++_generation;
    List<ShortReview> reviews;
    try {
      reviews = widget.loader != null
          ? await widget.loader!(code)
          : await shortReviewAggregator.reviewsForCode(
              code,
              siteExtra: widget.siteExtra,
            );
    } catch (_) {
      reviews = const [];
    }
    if (!mounted || generation != _generation) return;
    setState(() => _reviews = reviews);
  }

  @override
  Widget build(BuildContext context) {
    if (_reviews.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('film-short-reviews'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '短评 · ${_reviews.length}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: moyiGold,
            ),
          ),
          const SizedBox(height: 8),
          for (final review in _reviews.take(10)) _row(review),
        ],
      ),
    );
  }

  Widget _row(ShortReview review) {
    final meta = [
      if (review.author.isNotEmpty) review.author,
      if (review.score > 0) '${review.score.toStringAsFixed(1)} 分',
      if (review.likes > 0) '赞 ${review.likes}',
      if (review.dateLabel.isNotEmpty) review.dateLabel,
    ].join(' · ');
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: moyiCardDecoration(radius: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: moyiGold.withValues(alpha: 0.6)),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  review.source.label,
                  style: TextStyle(fontSize: 11, color: moyiGold),
                ),
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            review.content,
            style: const TextStyle(
              fontSize: 13,
              height: 1.45,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
