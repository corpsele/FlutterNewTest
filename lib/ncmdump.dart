import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutternewtest/utils/globalutils.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:io';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:path/path.dart' as p;
import 'package:ncmdump/ncmdump.dart';
import '../core/ncm_service.dart';
import '../core/pick_service.dart';

class NCMDump extends StatefulWidget {
  NCMDump({super.key}) {
    GlobalUtils.initDeviceW_H();
  }

  @override
  State<NCMDump> createState() => NCMDumpState();
}

class NCMDumpState extends State<NCMDump> {
  void hideKeyboard() => FocusManager.instance.primaryFocus?.unfocus();

  final double appBarHeight = 44;
  bool _busy = false;

  late List<File> listFiles;

  List<TableRow> listRow = [
    TableRow(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(12, 0, 0, 0),
        child: const Text(
          "",
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
          ),
        ),
      ),
    ]),
  ];

  @override
  void initState() {
    super.initState();

    listFiles = [];
  }

  Future<void> restoreData(List<File> files) async {
    setState(() {
      for (int i = 0; i < files.length; i++) {
        File file = files[i];
        listRow.add(
          TableRow(children: [
            Container(
              alignment: Alignment.centerLeft,

              padding: const EdgeInsets.fromLTRB(12, 0, 0, 0),
              child: Text("序号$i  ${file.path}"
                ,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                ),
              ),
            ),
          ]),
        );
      }
    });
  }

  Future<void> _pickAndConvertNcm() async {
    final picked = await PickService.pickAny(
      extensions: const ['ncm'],
      allowMultiple: true,
    );
    if (picked.isEmpty) return;

    _busy = true;

    for (int i = 0; i < picked.length; i++) {
      PickedFile pickedFile = picked[i];
      File file = File(pickedFile.path ?? "");
      listFiles.add(file);
      String extension = p.extension(pickedFile.path ?? "");
      if(extension.isEmpty){
        listFiles.removeAt(i);
      }else if(extension.contains("ncm") == false){
        listFiles.removeAt(i);
      }
    }

    // 打开不可关闭的 loading
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('正在转换 NCM…'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    setState(() {
      restoreData(listFiles);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ncm正在转换中')),
        );
      }
    });
    try {
      final results = await NcmService.convertAll(
        inputPaths: picked.map((e) => e.path).toList(),
        outputDir: '/storage/emulated/0/Download',
        onProgress: (done, total, path) {
          // setState(() => _log = '($done/$total) ${path.split('/').last}');
          setState(() {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('($done/$total) ${path.split('/').last}')),
              );
            }
          });
        },
      );
      // setState(() => _log = '完成 ${results.length} 个：'
          // '${results.map((r) => r.outputPath.split('/').last).join(', ')}');
      setState(() {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('完成 ${results.length} 个：'
              '${results.map((r) => r.outputPath.split('/').last).join(', ')}')),
          );
        }
      });
    } catch (e) {
      // setState(() => _log = '失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('失败: $e')),
        );
      }
    } finally {

      setState(() => _busy = false);
      setState(() {
        listFiles.clear();
        restoreData(listFiles);
        if (mounted) Navigator.of(context, rootNavigator: true).pop();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('转换完成')),
          );
        }
      });
    }
  }

  Future<List<File>?> setPickupFiles() async {
    List<File> files = [];
    // FilePickerResult? result =
    // await FilePicker.pickFiles(allowMultiple: true);

    List<PlatformFile> result = await FilePicker.pickFiles(
      type: FileType.any,
    );

    if (result.isNotEmpty) {
      for (int i = 0; i < result.length; i++) {
        PlatformFile platformFile = result[i];
        File file = File(platformFile.path ?? "");
        files.add(file);
        String extension = p.extension(platformFile.path ?? "");
        if(extension.isEmpty){
          files.removeAt(i);
        }else if(extension.contains("ncm") == false){
          files.removeAt(i);
        }
      }
      // files = result.paths.map((path) => File(path!)).toList();
      // for (int i = 0; i< files.length; i++){
      //   File file = files[i];
      //   String extension = p.extension(file.path);
      //   if(extension.isEmpty){
      //     files.removeAt(i);
      //   }else if(extension.contains("ncm") == false){
      //     files.removeAt(i);
      //   }
      // }
    } else {
      // User canceled the picker
    }
    return files;
  }

  Future<void> doDumpMethod() async{
    print("listFiles = $listFiles");
    for(int i = 0; i < listFiles.length; i++){
      File file = listFiles[i];
      final ncm = NCM();

      final raw = await file.readAsBytes();
      ncm.setRaw(raw);
      try {
        ncm.parse();
      }catch(e){
        print("e = $e");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('ncm转换失败，错误：${e}')),
          );
        }
      }
      const dir = '/storage/emulated/0/Download';
      final d = Directory(dir);
      if (!await d.exists()) await d.create(recursive: true);
      final dest = '${d.path}/${ncm.meta.artist}-${ncm.meta.musicName}.${ncm.meta.format}';
      await File(dest).writeAsBytes(ncm.music);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ncm转换成功，保存至$dest')),
        );
      }
      listFiles.clear();
      restoreData(listFiles);
    }

  }

  getBody() {
    return Center(
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(
                width: 20,
                height: 50,
                // child: MaterialButton(
                //   child: const Text("选择文件"),
                //   onPressed: () {
                //     setPickupFiles().then((value) {
                //       if (value != null) {
                //         listFiles = value;
                //         restoreData(listFiles);
                //       }
                //
                //     });
                //   },
                // ),
              ),
              const Spacer(),
              SizedBox(
                width: 100,
                height: 50,
                child: MaterialButton(
                  child: const Text("转换"),
                  onPressed: () {
                    print("listFiles = $listFiles");
                    // doDumpMethod();
                    if (_busy == false) {
                      _pickAndConvertNcm();
                    }

                  },
                ),
              ),
              const Spacer(),
              const SizedBox(width: 50,),
            ],
          ),

          SizedBox(
            width: GlobalUtils.screenW.toDouble() - 100,
            height: GlobalUtils.screenH - 50 - appBarHeight - MediaQuery.of(context).padding.top,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: IntrinsicColumnWidth(),
                1: FlexColumnWidth(),
              },
              border: TableBorder.all(
                color: Colors.black,
                width: 1,
              ),
              children: listRow,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Object title = ModalRoute.of(context)?.settings.arguments ?? Object();

    // final GlobalKey appBarKey = GlobalKey();
    //
    // final double appBarHeight =
    //     (appBarKey.currentContext!.findRenderObject() as AppBar)
    //         .preferredSize
    //         .height;

    // TODO: implement build
    return GestureDetector(
      onTap: hideKeyboard,
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(appBarHeight),
          child: AppBar(
            // TRY THIS: Try changing the color here to a specific color (to
            // Colors.amber, perhaps?) and trigger a hot reload to see the AppBar
            // change color while the other colors stay the same.
            backgroundColor: Theme.of(context).colorScheme.inversePrimary,
            // Here we take the value from the MyHomePage object that was created by
            // the App.build method, and use it to set our appbar title.
            title: Text(title.toString()),
          ),
        ),
        body: getBody(),
        resizeToAvoidBottomInset: false,
      ),
    );
  }
}
