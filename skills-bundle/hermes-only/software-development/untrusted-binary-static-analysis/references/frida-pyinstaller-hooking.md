# Frida Runtime Hooking for PyInstaller EXE

## When to use
Need to observe/modify function calls at runtime in a PyInstaller-packed app
without source code. For security audit PoCs, license flow verification,
or API interception proof.

## Hookable targets in `pythonXXX.dll`

| C API Function | Hookable | Notes |
|---|---|---|
| `PyObject_Call(callable, args, kwargs)` | YES (recommended) | Stable API, all Python calls flow through here |
| `PyObject_CallOneArg` | YES | Single-arg fast path |
| `PyObject_GetAttrString` | YES | Attribute access observer |
| `_PyEval_EvalFrameDefault` | RISKY | Internal ABI, arg is `_PyInterpreterFrame*` not `PyFrameObject*`, WILL CRASH if you call `PyFrame_GetCode()` on it |

### NOT hookable
- Python function by name (no native address)
- Bytecode opcodes (inside the eval loop, not discrete C functions)

## Hook pattern: PyObject_Call

```javascript
// Auto-detect python DLL
var pyDll = null;
Process.enumerateModules().forEach(function(m) {
    if (m.name.match(/^python\d+\.dll$/i) && m.name !== "python3.dll") {
        pyDll = m;
    }
});

var PyObject_Call = pyDll.getExportByName("PyObject_Call");
var PyObject_GetAttrString = pyDll.getExportByName("PyObject_GetAttrString");
var PyUnicode_AsUTF8 = pyDll.getExportByName("PyUnicode_AsUTF8");
var PyFloat_FromDouble = pyDll.getExportByName("PyFloat_FromDouble");
var PyFloat_AsDouble = pyDll.getExportByName("PyFloat_AsDouble");
var Py_DecRef = pyDll.getExportByName("Py_DecRef");
var PyErr_Clear = pyDll.getExportByName("PyErr_Clear");

// Wrap as NativeFunction
var _PyObject_GetAttrString = new NativeFunction(PyObject_GetAttrString, "pointer", ["pointer", "pointer"]);
var _PyUnicode_AsUTF8 = new NativeFunction(PyUnicode_AsUTF8, "pointer", ["pointer"]);
var _Py_DecRef = new NativeFunction(Py_DecRef, "void", ["pointer"]);
var _PyErr_Clear = new NativeFunction(PyErr_Clear, "void", []);
var _PyFloat_AsDouble = new NativeFunction(PyFloat_AsDouble, "double", ["pointer"]);
var _PyFloat_FromDouble = new NativeFunction(PyFloat_FromDouble, "pointer", ["double"]);

function getFuncName(callable) {
    var attrs = ["__qualname__", "__name__"];
    for (var i = 0; i < attrs.length; i++) {
        var attrStr = Memory.allocUtf8String(attrs[i]);
        var nameObj = _PyObject_GetAttrString(callable, attrStr);
        if (nameObj.isNull()) { _PyErr_Clear(); continue; }
        var utf8 = _PyUnicode_AsUTF8(nameObj);
        if (!utf8.isNull()) {
            var name = utf8.readUtf8String();
            _Py_DecRef(nameObj);
            return name;
        }
        _Py_DecRef(nameObj);
    }
    return null;
}

Interceptor.attach(PyObject_Call, {
    onEnter: function(args) {
        var name = getFuncName(args[0]);
        this.matched = (name === "target_function");
        if (this.matched) console.log("[Hook] " + name);
    },
    onLeave: function(retval) {
        if (!this.matched) return;
        // Modify return: create new PyFloat, replace retval
        var orig = _PyFloat_AsDouble(retval);
        _PyErr_Clear();
        var newVal = _PyFloat_FromDouble(orig * 0.5);
        retval.replace(newVal);
    }
});
```

## Risks

| Risk | Impact | Mitigation |
|---|---|---|
| Wrong ABI (x86 vs x64) | Crash | Check `Process.arch` first |
| No GIL held | Corruption | Use `PyGILState_Ensure/Release` if hooking from non-Python thread |
| `PyFloat_AsDouble` returns -1.0 on error | Logic bug | Call `PyErr_Clear()` after |
| High call volume through `PyObject_Call` | Slow | Filter by `getFuncName`, return early |
| Memory leak (missing DecRef) | Gradual leak | `_Py_DecRef` every PyObject* created from C API |
| PyInstaller onefile: DLL loads late | Hook miss | Use `frida -f app.exe` not `-p PID` |

## Demo workflow (on Windows)

```powershell
# Prerequisites
pip install frida frida-tools pyinstaller

# 1. Build demo
pyinstaller --onefile demo_app.py

# 2. Run demo (Terminal 1)
dist\demo_app.exe
# Note the PID, press Enter when Frida attached

# 3. Attach Frida (Terminal 2)
frida -p <PID> -l hook_pyobject_call.js

# 4. Press Enter in demo app → see hooked output

# For real target:
frida -f Garena_Licensed.exe -l analyze_target.js --no-pause
```

## python314.dll export stats (from this session's analysis)
- Total Py* exports: 1811
- All key APIs available: PyObject_Call, PyFloat_AsDouble/FromDouble,
  PyTuple_Size/GetItem, PyUnicode_AsUTF8, Py_DecRef, PyErr_Clear,
  PyGILState_Ensure/Release
- `_PyEval_EvalFrameDefault` exported but NOT SAFE to hook
  (internal frame pointer, not public PyFrameObject)

## Method comparison

| Method | Difficulty | Stability | Observe args | Modify return | Note |
|--------|-----------|-----------|-------------|--------------|------|
| PyObject_Call hook | Medium | High | Yes (PyTuple) | Yes (PyFloat_FromDouble) | **Recommended** |
| _PyEval_EvalFrameDefault | High | Low | Unsafe | No | Internal ABI |
| PyRun_SimpleString inject | Low | Medium | Indirect | Indirect | Inject Python into process |
| Bytecode patch (.pyc) | High | Medium | N/A | N/A | Offline, not runtime |
| DLL proxy | Medium | High | Varies | Varies | Replace DLL, hook entry |
