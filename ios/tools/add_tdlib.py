#!/usr/bin/env python3
# Fügt das Swift-Paket TDLibFramework (offizielle Telegram-Bibliothek TDLib) zum App-Target "Erinna" hinzu.
# Aufruf: python3 tools/add_tdlib.py Erinna.xcodeproj/project.pbxproj <TAG>   (z. B. 1.8.31-63c7d030)
import re, shutil, sys

path, version = sys.argv[1], sys.argv[2]
s = open(path, encoding="utf-8").read()
if "TDLibFramework" in s:
    print("TDLibFramework ist schon eingetragen, nichts geändert.")
    sys.exit(0)
shutil.copy(path, path + ".vor-telegram")
PKG, DEP, BF = "E1B7E1E6A0000000000000A1", "E1B7E1E6A0000000000000A2", "E1B7E1E6A0000000000000A3"
for i in (PKG, DEP, BF):
    assert i not in s, "ID schon vergeben: " + i

# 1) App-Target "Erinna" (nicht die Teilen-Erweiterung): Produkt-Abhängigkeit
m = re.search(r"(\t\t\w{24} /\* Erinna \*/ = \{\n\t\t\tisa = PBXNativeTarget;.*?\n\t\t\};\n)", s, re.S)
assert m, "App-Target Erinna nicht gefunden"
target = m.group(1)
fw = re.search(r"(\w{24}) /\* Frameworks \*/", target)
assert fw, "Frameworks-Phase im App-Target nicht gefunden"
fw = fw.group(1)
if "packageProductDependencies = (\n" in target:
    new_target = target.replace("packageProductDependencies = (\n",
                                "packageProductDependencies = (\n\t\t\t\t%s /* TDLibFramework */,\n" % DEP, 1)
else:
    new_target = target.replace("\t\t\tproductName = ",
                                "\t\t\tpackageProductDependencies = (\n\t\t\t\t%s /* TDLibFramework */,\n\t\t\t);\n\t\t\tproductName = " % DEP, 1)
assert new_target != target
s = s.replace(target, new_target, 1)

# 2) Frameworks-Phase des App-Targets: Bibliothek verlinken
pat = re.compile(r"(\t\t%s /\* Frameworks \*/ = \{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = \d+;\n\t\t\tfiles = \(\n)" % fw)
assert pat.search(s), "PBXFrameworksBuildPhase nicht gefunden"
s = pat.sub(lambda mm: mm.group(1) + "\t\t\t\t%s /* TDLibFramework in Frameworks */,\n" % BF, s, count=1)

# 3) PBXBuildFile
entry = "\t\t%s /* TDLibFramework in Frameworks */ = {isa = PBXBuildFile; productRef = %s /* TDLibFramework */; };\n" % (BF, DEP)
if "/* Begin PBXBuildFile section */\n" in s:
    s = s.replace("/* Begin PBXBuildFile section */\n", "/* Begin PBXBuildFile section */\n" + entry, 1)
else:
    s = s.replace("/* Begin PBXFileReference section */",
                  "/* Begin PBXBuildFile section */\n" + entry + "/* End PBXBuildFile section */\n\n/* Begin PBXFileReference section */", 1)

# 4) Paket am Projekt
pm = re.search(r"(\t\t\w{24} /\* Project object \*/ = \{\n\t\t\tisa = PBXProject;.*?\n\t\t\};\n)", s, re.S)
assert pm, "PBXProject nicht gefunden"
proj = pm.group(1)
ref = '\t\t\t\t%s /* XCRemoteSwiftPackageReference "TDLibFramework" */,\n' % PKG
if "packageReferences = (\n" in proj:
    newp = proj.replace("packageReferences = (\n", "packageReferences = (\n" + ref, 1)
else:
    newp = proj.replace("\t\t\tpreferredProjectObjectVersion", "\t\t\tpackageReferences = (\n" + ref + "\t\t\t);\n\t\t\tpreferredProjectObjectVersion", 1)
assert newp != proj, "packageReferences konnte nicht eingetragen werden"
s = s.replace(proj, newp, 1)

# 5) Paket- und Produkt-Objekte
remote = ('\t\t%s /* XCRemoteSwiftPackageReference "TDLibFramework" */ = {\n'
          '\t\t\tisa = XCRemoteSwiftPackageReference;\n'
          '\t\t\trepositoryURL = "https://github.com/Swiftgram/TDLibFramework";\n'
          '\t\t\trequirement = {\n\t\t\t\tkind = exactVersion;\n\t\t\t\tversion = "%s";\n\t\t\t};\n\t\t};\n') % (PKG, version)
product = ('\t\t%s /* TDLibFramework */ = {\n'
           '\t\t\tisa = XCSwiftPackageProductDependency;\n'
           '\t\t\tpackage = %s /* XCRemoteSwiftPackageReference "TDLibFramework" */;\n'
           '\t\t\tproductName = TDLibFramework;\n\t\t};\n') % (DEP, PKG)
add = ""
if "/* Begin XCRemoteSwiftPackageReference section */\n" in s:
    s = s.replace("/* Begin XCRemoteSwiftPackageReference section */\n", "/* Begin XCRemoteSwiftPackageReference section */\n" + remote, 1)
else:
    add += "\n/* Begin XCRemoteSwiftPackageReference section */\n" + remote + "/* End XCRemoteSwiftPackageReference section */\n"
if "/* Begin XCSwiftPackageProductDependency section */\n" in s:
    s = s.replace("/* Begin XCSwiftPackageProductDependency section */\n", "/* Begin XCSwiftPackageProductDependency section */\n" + product, 1)
else:
    add += "\n/* Begin XCSwiftPackageProductDependency section */\n" + product + "/* End XCSwiftPackageProductDependency section */\n"
if add:
    assert "/* End XCConfigurationList section */\n" in s
    s = s.replace("/* End XCConfigurationList section */\n", "/* End XCConfigurationList section */\n" + add, 1)

open(path, "w", encoding="utf-8").write(s)
print("TDLibFramework %s eingetragen (Sicherung: %s.vor-telegram)" % (version, path))
