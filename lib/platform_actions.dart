import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'library.dart';

const actions = MethodChannel('top.k4le.nio_radio/actions');

String previewTime(Episode episode) {
  final date = beijingTime(episode.liveStartTime);
  return '${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')} 北京时间';
}

Future<void> platformAction(
  BuildContext context,
  String name,
  Map<String, Object> args,
  String error,
) async {
  try {
    await actions.invokeMethod<void>(name, args);
  } on Exception {
    if (context.mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
  }
}

Future<void> addReminder(BuildContext context, Episode episode) =>
    platformAction(context, 'calendar', {
      'title': 'NIO Radio · ${episode.title}',
      'start': episode.liveStartTime,
      if (episode.liveDuration > 0)
        'end': episode.liveStartTime + episode.liveDuration,
    }, '无法打开日历，请检查日历应用');
