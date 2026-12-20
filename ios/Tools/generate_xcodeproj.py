#!/usr/bin/env python3
"""Generate PhotoBackup.xcodeproj/project.pbxproj deterministically.

Usage: python3 Tools/generate_xcodeproj.py
Re-run after adding/removing Swift files so the project stays in sync.
"""
import hashlib
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "PhotoBackupApp")
TESTS = os.path.join(ROOT, "PhotoBackupTests")


def uid(seed):
    return hashlib.sha256(seed.encode("utf-8")).hexdigest()[:24].upper()


def walk_swift(directory):
    out = []
    for dirpath, _, files in os.walk(directory):
        for name in sorted(files):
            if name.endswith(".swift"):
                out.append(os.path.join(dirpath, name))
    return sorted(out)


app_files = walk_swift(APP)
test_files = walk_swift(TESTS)

lines = []
w = lines.append

w("// !$*UTF8*$!")
w("{")
w("\tarchiveVersion = 1;")
w("\tclasses = {")
w("\t};")
w("\tobjectVersion = 56;")
w("\tobjects = {")

# ---------- PBXBuildFile ----------
w("\n\t\t/* Begin PBXBuildFile section */")
for path in app_files + test_files:
    w(f"\t\t{uid('bf-' + path)} /* {os.path.basename(path)} in Sources */ = {{isa = PBXBuildFile; fileRef = {uid('fr-' + path)} /* {os.path.basename(path)} */; }};")
resources_path = os.path.join(APP, "Resources", "Assets.xcassets")
w(f"\t\t{uid('bf-resources')} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {uid('fr-resources')} /* Assets.xcassets */; }};")
w("\t\t/* End PBXBuildFile section */")

# ---------- PBXFileReference ----------
w("\n\t\t/* Begin PBXFileReference section */")
for path in app_files + test_files:
    w(f"\t\t{uid('fr-' + path)} /* {os.path.basename(path)} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {os.path.basename(path)}; sourceTree = \"<group>\"; }};")
w(f"\t\t{uid('fr-product-app')} /* BaBe.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = BaBe.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
w(f"\t\t{uid('fr-product-test')} /* BaBeTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = BaBeTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};")
w(f"\t\t{uid('fr-resources')} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = \"<group>\"; }};")
w("\t\t/* End PBXFileReference section */")

# ---------- PBXFrameworksBuildPhase ----------
w("\n\t\t/* Begin PBXFrameworksBuildPhase section */")
w(f"\t\t{uid('fw-app')} /* Frameworks */ = {{")
w("\t\t\tisa = PBXFrameworksBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w(f"\t\t{uid('fw-test')} /* Frameworks */ = {{")
w("\t\t\tisa = PBXFrameworksBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w("\t\t/* End PBXFrameworksBuildPhase section */")

# ---------- PBXContainerItemProxy ----------
w("\n\t\t/* Begin PBXContainerItemProxy section */")
w(f"\t\t{uid('proxy-test-app')} /* PBXContainerItemProxy */ = {{")
w("\t\t\tisa = PBXContainerItemProxy;")
w(f"\t\t\tcontainerPortal = {uid('project')} /* Project object */;")
w("\t\t\tproxyType = 1;")
w(f"\t\t\tremoteGlobalIDString = {uid('target-app')};")
w("\t\t\tremoteInfo = BaBe;")
w("\t\t};")
w("\t\t/* End PBXContainerItemProxy section */")

# ---------- PBXTargetDependency ----------
w("\n\t\t/* Begin PBXTargetDependency section */")
w(f"\t\t{uid('dep-test-app')} /* PBXTargetDependency */ = {{")
w("\t\t\tisa = PBXTargetDependency;")
w(f"\t\t\ttarget = {uid('target-app')} /* BaBe */;")
w(f"\t\t\ttargetProxy = {uid('proxy-test-app')} /* PBXContainerItemProxy */;")
w("\t\t};")
w("\t\t/* End PBXTargetDependency section */")

# ---------- PBXGroup ----------
w("\n\t\t/* Begin PBXGroup section */")
w(f"\t\t{uid('group-main')} = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (")
w(f"\t\t\t\t{uid('group-app')} /* PhotoBackupApp */,")
w(f"\t\t\t\t{uid('group-tests')} /* BaBeTests */,")
w(f"\t\t\t\t{uid('group-products')} /* Products */,")
w("\t\t\t);")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")
w(f"\t\t{uid('group-products')} /* Products */ = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (")
w(f"\t\t\t\t{uid('fr-product-app')} /* BaBe.app */,")
w(f"\t\t\t\t{uid('fr-product-test')} /* BaBeTests.xctest */,")
w("\t\t\t);")
w("\t\t\tname = Products;")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")
w(f"\t\t{uid('group-app')} /* PhotoBackupApp */ = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (")
for path in app_files:
    rel = os.path.relpath(path, APP).replace(os.sep, "/")
    w(f"\t\t\t\t{uid('fr-' + path)} /* {os.path.basename(path)} */,")
w(f"\t\t\t\t{uid('fr-resources')} /* Assets.xcassets */,")
w("\t\t\t);")
w("\t\t\tpath = PhotoBackupApp;")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")
w(f"\t\t{uid('group-tests')} /* BaBeTests */ = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (")
for path in test_files:
    w(f"\t\t\t\t{uid('fr-' + path)} /* {os.path.basename(path)} */,")
w("\t\t\t);")
w("\t\t\tpath = PhotoBackupTests;")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")
w("\t\t/* End PBXGroup section */")

# ---------- PBXNativeTarget ----------
w("\n\t\t/* Begin PBXNativeTarget section */")
w(f"\t\t{uid('target-app')} /* BaBe */ = {{")
w("\t\t\tisa = PBXNativeTarget;")
w(f"\t\t\tbuildConfigurationList = {uid('conflist-app')} /* Build configuration list for PBXNativeTarget \"BaBe\" */;")
w("\t\t\tbuildPhases = (")
w(f"\t\t\t\t{uid('sources-app')} /* Sources */,")
w(f"\t\t\t\t{uid('fw-app')} /* Frameworks */,")
w(f"\t\t\t\t{uid('resources-app')} /* Resources */,")
w("\t\t\t);")
w("\t\t\tbuildRules = (")
w("\t\t\t);")
w("\t\t\tdependencies = (")
w("\t\t\t);")
w("\t\t\tname = BaBe;")
w("\t\t\tproductName = BaBe;")
w(f"\t\t\tproductReference = {uid('fr-product-app')} /* BaBe.app */;")
w("\t\t\tproductType = \"com.apple.product-type.application\";")
w("\t\t};")
w(f"\t\t{uid('target-test')} /* BaBeTests */ = {{")
w("\t\t\tisa = PBXNativeTarget;")
w(f"\t\t\tbuildConfigurationList = {uid('conflist-test')} /* Build configuration list for PBXNativeTarget \"BaBeTests\" */;")
w("\t\t\tbuildPhases = (")
w(f"\t\t\t\t{uid('sources-test')} /* Sources */,")
w(f"\t\t\t\t{uid('fw-test')} /* Frameworks */,")
w("\t\t\t);")
w("\t\t\tbuildRules = (")
w("\t\t\t);")
w("\t\t\tdependencies = (")
w(f"\t\t\t\t{uid('dep-test-app')} /* PBXTargetDependency */,")
w("\t\t\t);")
w("\t\t\tname = BaBeTests;")
w("\t\t\tproductName = BaBeTests;")
w(f"\t\t\tproductReference = {uid('fr-product-test')} /* BaBeTests.xctest */;")
w("\t\t\tproductType = \"com.apple.product-type.bundle.unit-test\";")
w("\t\t};")
w("\t\t/* End PBXNativeTarget section */")

# ---------- PBXProject ----------
w("\n\t\t/* Begin PBXProject section */")
w(f"\t\t{uid('project')} /* Project object */ = {{")
w("\t\t\tisa = PBXProject;")
w("\t\t\tattributes = {")
w("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
w("\t\t\t\tLastUpgradeCheck = 1600;")
w("\t\t\t};")
w(f"\t\t\tbuildConfigurationList = {uid('conflist-project')} /* Build configuration list for PBXProject \"BaBe\" */;")
w("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
w("\t\t\tdevelopmentRegion = en;")
w("\t\t\thasScannedForEncodings = 0;")
w("\t\t\tknownRegions = (")
w("\t\t\t\ten,")
w("\t\t\t\tBase,")
w("\t\t\t);")
w(f"\t\t\tmainGroup = {uid('group-main')};")
w("\t\t\tproductRefGroup = " + uid('group-products') + " /* Products */;")
w("\t\t\tprojectDirPath = \"\";")
w("\t\t\tprojectRoot = \"\";")
w("\t\t\ttargets = (")
w(f"\t\t\t\t{uid('target-app')} /* BaBe */,")
w(f"\t\t\t\t{uid('target-test')} /* BaBeTests */,")
w("\t\t\t);")
w("\t\t};")
w("\t\t/* End PBXProject section */")

# ---------- PBXResourcesBuildPhase ----------
w("\n\t\t/* Begin PBXResourcesBuildPhase section */")
w(f"\t\t{uid('resources-app')} /* Resources */ = {{")
w("\t\t\tisa = PBXResourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
w(f"\t\t\t\t{uid('bf-resources')} /* Assets.xcassets in Resources */,")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w("\t\t/* End PBXResourcesBuildPhase section */")

# ---------- PBXSourcesBuildPhase ----------
w("\n\t\t/* Begin PBXSourcesBuildPhase section */")
w(f"\t\t{uid('sources-app')} /* Sources */ = {{")
w("\t\t\tisa = PBXSourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
for path in app_files:
    w(f"\t\t\t\t{uid('bf-' + path)} /* {os.path.basename(path)} in Sources */,")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w(f"\t\t{uid('sources-test')} /* Sources */ = {{")
w("\t\t\tisa = PBXSourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
for path in test_files:
    w(f"\t\t\t\t{uid('bf-' + path)} /* {os.path.basename(path)} in Sources */,")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w("\t\t/* End PBXSourcesBuildPhase section */")

# ---------- XCBuildConfiguration ----------
w("\n\t\t/* Begin XCBuildConfiguration section */")
common_app = [
    ("ASSETCATALOG_COMPILER_APPICON_NAME", "AppIcon"),
    ("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME", "AccentColor"),
    ("CODE_SIGN_STYLE", "Automatic"),
    ("ENABLE_TESTABILITY", "YES"),
    ("CURRENT_PROJECT_VERSION", "1"),
    ("GENERATE_INFOPLIST_FILE", "NO"),
    ("INFOPLIST_FILE", "PhotoBackupApp/Resources/Info.plist"),
    ("IPHONEOS_DEPLOYMENT_TARGET", "16.0"),
    ("MARKETING_VERSION", "1.0.0"),
    ("PRODUCT_BUNDLE_IDENTIFIER", "com.personal.photobackup"),
    ("PRODUCT_NAME", "$(TARGET_NAME)"),
    ("SWIFT_EMIT_LOC_STRINGS", "YES"),
    ("SWIFT_VERSION", "5.9"),
    ("TARGETED_DEVICE_FAMILY", "1"),
]
configs = [
    (uid('cfg-project-debug'), "Debug", "project", []),
    (uid('cfg-project-release'), "Release", "project", []),
    (uid('cfg-app-debug'), "Debug", "app", common_app),
    (uid('cfg-app-release'), "Release", "app", common_app),
    (uid('cfg-test-debug'), "Debug", "test", [
        ("PRODUCT_BUNDLE_IDENTIFIER", "com.personal.photobackup.tests"),
        ("PRODUCT_NAME", "$(TARGET_NAME)"),
        ("SWIFT_VERSION", "5.9"),
        ("IPHONEOS_DEPLOYMENT_TARGET", "16.0"),
    ]),
    (uid('cfg-test-release'), "Release", "test", [
        ("PRODUCT_BUNDLE_IDENTIFIER", "com.personal.photobackup.tests"),
        ("PRODUCT_NAME", "$(TARGET_NAME)"),
        ("SWIFT_VERSION", "5.9"),
        ("IPHONEOS_DEPLOYMENT_TARGET", "16.0"),
    ]),
]
for cfg_id, name, kind, settings in configs:
    w(f"\t\t{cfg_id} /* {name} */ = {{")
    w("\t\t\tisa = XCBuildConfiguration;")
    w("\t\t\tbuildSettings = {")
    if kind == "project":
        w("\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;")
        w("\t\t\t\tCLANG_ENABLE_MODULES = YES;")
        w("\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;")
        w("\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;")
        w("\t\t\t\tGCC_C_LANGUAGE_STANDARD = gnu17;")
        w("\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 16.0;")
        w("\t\t\t\tSDKROOT = iphoneos;")
        w("\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;")
        w("\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-Onone\";" if name == "Debug" else "\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = \"-O\";")
    else:
        for key, value in settings:
            # OpenStep plist：含 $(...) 宏的值必须加引号，否则 Xcode 解析报
            # "missing semicolon in dictionary"（xcodebuild exit 74）。
            rendered = f'"{value}"' if "$(" in value else value
            w(f"\t\t\t\t{key} = {rendered};")
    w("\t\t\t};")
    w(f"\t\t\tname = {name};")
    w("\t\t};")
w("\t\t/* End XCBuildConfiguration section */")

# ---------- XCConfigurationList ----------
w("\n\t\t/* Begin XCConfigurationList section */")
for key, label, debug_id, release_id in [
    ('conflist-project', 'PBXProject "BaBe"', uid('cfg-project-debug'), uid('cfg-project-release')),
    ('conflist-app', 'PBXNativeTarget "BaBe"', uid('cfg-app-debug'), uid('cfg-app-release')),
    ('conflist-test', 'PBXNativeTarget "BaBeTests"', uid('cfg-test-debug'), uid('cfg-test-release')),
]:
    w(f"\t\t{uid(key)} /* Build configuration list for {label} */ = {{")
    w("\t\t\tisa = XCConfigurationList;")
    w("\t\t\tbuildConfigurations = (")
    w(f"\t\t\t\t{debug_id} /* Debug */,")
    w(f"\t\t\t\t{release_id} /* Release */,")
    w("\t\t\t);")
    w("\t\t\tdefaultConfigurationIsVisible = 0;")
    w(f"\t\t\tdefaultConfigurationName = Release;")
    w("\t\t};")
w("\t\t/* End XCConfigurationList section */")

w("\t};")
w(f"\trootObject = {uid('project')} /* Project object */;")
w("}")

project_dir = os.path.join(ROOT, "PhotoBackup.xcodeproj")
os.makedirs(project_dir, exist_ok=True)
out_path = os.path.join(project_dir, "project.pbxproj")
with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")

print(f"Wrote {out_path}")
print(f"App Swift files: {len(app_files)}, Test Swift files: {len(test_files)}")
