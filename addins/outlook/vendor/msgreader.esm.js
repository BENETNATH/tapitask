var __getOwnPropNames = Object.getOwnPropertyNames;
var __commonJS = (cb, mod) => function __require() {
  try {
    return mod || (0, cb[__getOwnPropNames(cb)[0]])((mod = { exports: {} }).exports, mod), mod.exports;
  } catch (e) {
    throw mod = 0, e;
  }
};

// package/lib/utils.js
var require_utils = __commonJS({
  "package/lib/utils.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", {
      value: true
    });
    exports.arraysEqual = arraysEqual;
    exports.uInt2int = uInt2int;
    function arraysEqual(a, b) {
      if (a === b) return true;
      if (a == null || b == null) return false;
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] !== b[i]) return false;
      }
      return true;
    }
    function uInt2int(data) {
      var result = new Array(data.length);
      for (var i = 0; i < data.length; i++) {
        result[i] = data[i] << 24 >> 24;
      }
      return result;
    }
  }
});

// package/lib/const.js
var require_const = __commonJS({
  "package/lib/const.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", {
      value: true
    });
    var _utils = require_utils();
    exports.default = {
      FILE_HEADER: (0, _utils.uInt2int)([208, 207, 17, 224, 161, 177, 26, 225]),
      MSG: {
        UNUSED_BLOCK: -1,
        END_OF_CHAIN: -2,
        S_BIG_BLOCK_SIZE: 512,
        S_BIG_BLOCK_MARK: 9,
        L_BIG_BLOCK_SIZE: 4096,
        L_BIG_BLOCK_MARK: 12,
        SMALL_BLOCK_SIZE: 64,
        BIG_BLOCK_MIN_DOC_SIZE: 4096,
        HEADER: {
          PROPERTY_START_OFFSET: 48,
          BAT_START_OFFSET: 76,
          BAT_COUNT_OFFSET: 44,
          SBAT_START_OFFSET: 60,
          SBAT_COUNT_OFFSET: 64,
          XBAT_START_OFFSET: 68,
          XBAT_COUNT_OFFSET: 72
        },
        PROP: {
          NO_INDEX: -1,
          PROPERTY_SIZE: 128,
          NAME_SIZE_OFFSET: 64,
          MAX_NAME_LENGTH: (
            /*NAME_SIZE_OFFSET*/
            64 / 2 - 1
          ),
          TYPE_OFFSET: 66,
          PREVIOUS_PROPERTY_OFFSET: 68,
          NEXT_PROPERTY_OFFSET: 72,
          CHILD_PROPERTY_OFFSET: 76,
          START_BLOCK_OFFSET: 116,
          SIZE_OFFSET: 120,
          TYPE_ENUM: {
            DIRECTORY: 1,
            DOCUMENT: 2,
            ROOT: 5
          }
        },
        FIELD: {
          PREFIX: {
            ATTACHMENT: "__attach_version1.0",
            RECIPIENT: "__recip_version1.0",
            DOCUMENT: "__substg1."
          },
          // example (use fields as needed)
          NAME_MAPPING: {
            // email specific
            "0037": "subject",
            "0c1a": "senderName",
            "5d02": "senderEmail",
            "1000": "body",
            "007d": "headers",
            // attachment specific
            "3703": "extension",
            "3704": "fileNameShort",
            "3707": "fileName",
            "3712": "pidContentId",
            // recipient specific
            "3001": "name",
            "39fe": "email"
          },
          CLASS_MAPPING: {
            ATTACHMENT_DATA: "3701"
          },
          TYPE_MAPPING: {
            "001e": "string",
            "001f": "unicode",
            "0102": "binary"
          },
          DIR_TYPE: {
            INNER_MSG: "000d"
          }
        }
      }
    };
  }
});

// package/lib/DataStream.js
var require_DataStream = __commonJS({
  "package/lib/DataStream.js"(exports, module) {
    "use strict";
    var _typeof = typeof Symbol === "function" && typeof Symbol.iterator === "symbol" ? function(obj) {
      return typeof obj;
    } : function(obj) {
      return obj && typeof Symbol === "function" && obj.constructor === Symbol && obj !== Symbol.prototype ? "symbol" : typeof obj;
    };
    var DataStream = function DataStream2(arrayBuffer, byteOffset, endianness) {
      this._byteOffset = byteOffset || 0;
      if (arrayBuffer instanceof ArrayBuffer) {
        this.buffer = arrayBuffer;
      } else if ((typeof arrayBuffer === "undefined" ? "undefined" : _typeof(arrayBuffer)) == "object") {
        this.dataView = arrayBuffer;
        if (byteOffset) {
          this._byteOffset += byteOffset;
        }
      } else {
        this.buffer = new ArrayBuffer(arrayBuffer || 1);
      }
      this.position = 0;
      this.endianness = endianness == null ? DataStream2.LITTLE_ENDIAN : endianness;
    };
    DataStream.prototype = {};
    if (Uint8Array.prototype.BYTES_PER_ELEMENT === void 0) {
      Uint8Array.prototype.BYTES_PER_ELEMENT = Uint8Array.BYTES_PER_ELEMENT;
      Int8Array.prototype.BYTES_PER_ELEMENT = Int8Array.BYTES_PER_ELEMENT;
      Uint8ClampedArray.prototype.BYTES_PER_ELEMENT = Uint8ClampedArray.BYTES_PER_ELEMENT;
      Uint16Array.prototype.BYTES_PER_ELEMENT = Uint16Array.BYTES_PER_ELEMENT;
      Int16Array.prototype.BYTES_PER_ELEMENT = Int16Array.BYTES_PER_ELEMENT;
      Uint32Array.prototype.BYTES_PER_ELEMENT = Uint32Array.BYTES_PER_ELEMENT;
      Int32Array.prototype.BYTES_PER_ELEMENT = Int32Array.BYTES_PER_ELEMENT;
      Float64Array.prototype.BYTES_PER_ELEMENT = Float64Array.BYTES_PER_ELEMENT;
    }
    DataStream.prototype.save = function(filename) {
      var blob = new Blob(this.buffer);
      var URL = window.webkitURL || window.URL;
      if (URL && URL.createObjectURL) {
        var url = URL.createObjectURL(blob);
        var a = document.createElement("a");
        a.setAttribute("href", url);
        a.setAttribute("download", filename);
        a.click();
        URL.revokeObjectURL(url);
      } else {
        throw "DataStream.save: Can't create object URL.";
      }
    };
    DataStream.BIG_ENDIAN = false;
    DataStream.LITTLE_ENDIAN = true;
    DataStream.prototype._dynamicSize = true;
    Object.defineProperty(DataStream.prototype, "dynamicSize", {
      get: function get() {
        return this._dynamicSize;
      },
      set: function set(v) {
        if (!v) {
          this._trimAlloc();
        }
        this._dynamicSize = v;
      }
    });
    DataStream.prototype._byteLength = 0;
    Object.defineProperty(DataStream.prototype, "byteLength", { get: function get() {
      return this._byteLength - this._byteOffset;
    } });
    Object.defineProperty(DataStream.prototype, "buffer", {
      get: function get() {
        this._trimAlloc();
        return this._buffer;
      },
      set: function set(v) {
        this._buffer = v;
        this._dataView = new DataView(this._buffer, this._byteOffset);
        this._byteLength = this._buffer.byteLength;
      }
    });
    Object.defineProperty(DataStream.prototype, "byteOffset", {
      get: function get() {
        return this._byteOffset;
      },
      set: function set(v) {
        this._byteOffset = v;
        this._dataView = new DataView(this._buffer, this._byteOffset);
        this._byteLength = this._buffer.byteLength;
      }
    });
    Object.defineProperty(DataStream.prototype, "dataView", {
      get: function get() {
        return this._dataView;
      },
      set: function set(v) {
        this._byteOffset = v.byteOffset;
        this._buffer = v.buffer;
        this._dataView = new DataView(this._buffer, this._byteOffset);
        this._byteLength = this._byteOffset + v.byteLength;
      }
    });
    DataStream.prototype._realloc = function(extra) {
      if (!this._dynamicSize) {
        return;
      }
      var req = this._byteOffset + this.position + extra;
      var blen = this._buffer.byteLength;
      if (req <= blen) {
        if (req > this._byteLength) {
          this._byteLength = req;
        }
        return;
      }
      if (blen < 1) {
        blen = 1;
      }
      while (req > blen) {
        blen *= 2;
      }
      var buf = new ArrayBuffer(blen);
      var src = new Uint8Array(this._buffer);
      var dst = new Uint8Array(buf, 0, src.length);
      dst.set(src);
      this.buffer = buf;
      this._byteLength = req;
    };
    DataStream.prototype._trimAlloc = function() {
      if (this._byteLength == this._buffer.byteLength) {
        return;
      }
      var buf = new ArrayBuffer(this._byteLength);
      var dst = new Uint8Array(buf);
      var src = new Uint8Array(this._buffer, 0, dst.length);
      dst.set(src);
      this.buffer = buf;
    };
    DataStream.prototype.seek = function(pos) {
      var npos = Math.max(0, Math.min(this.byteLength, pos));
      this.position = isNaN(npos) || !isFinite(npos) ? 0 : npos;
    };
    DataStream.prototype.isEof = function() {
      return this.position >= this.byteLength;
    };
    DataStream.prototype.mapInt32Array = function(length, e) {
      this._realloc(length * 4);
      var arr = new Int32Array(this._buffer, this.byteOffset + this.position, length);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += length * 4;
      return arr;
    };
    DataStream.prototype.mapInt16Array = function(length, e) {
      this._realloc(length * 2);
      var arr = new Int16Array(this._buffer, this.byteOffset + this.position, length);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += length * 2;
      return arr;
    };
    DataStream.prototype.mapInt8Array = function(length) {
      this._realloc(length * 1);
      var arr = new Int8Array(this._buffer, this.byteOffset + this.position, length);
      this.position += length * 1;
      return arr;
    };
    DataStream.prototype.mapUint32Array = function(length, e) {
      this._realloc(length * 4);
      var arr = new Uint32Array(this._buffer, this.byteOffset + this.position, length);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += length * 4;
      return arr;
    };
    DataStream.prototype.mapUint16Array = function(length, e) {
      this._realloc(length * 2);
      var arr = new Uint16Array(this._buffer, this.byteOffset + this.position, length);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += length * 2;
      return arr;
    };
    DataStream.prototype.mapUint8Array = function(length) {
      this._realloc(length * 1);
      var arr = new Uint8Array(this._buffer, this.byteOffset + this.position, length);
      this.position += length * 1;
      return arr;
    };
    DataStream.prototype.mapFloat64Array = function(length, e) {
      this._realloc(length * 8);
      var arr = new Float64Array(this._buffer, this.byteOffset + this.position, length);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += length * 8;
      return arr;
    };
    DataStream.prototype.mapFloat32Array = function(length, e) {
      this._realloc(length * 4);
      var arr = new Float32Array(this._buffer, this.byteOffset + this.position, length);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += length * 4;
      return arr;
    };
    DataStream.prototype.readInt32Array = function(length, e) {
      length = length == null ? this.byteLength - this.position / 4 : length;
      var arr = new Int32Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readInt16Array = function(length, e) {
      length = length == null ? this.byteLength - this.position / 2 : length;
      var arr = new Int16Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readInt8Array = function(length) {
      length = length == null ? this.byteLength - this.position : length;
      var arr = new Int8Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readUint32Array = function(length, e) {
      length = length == null ? this.byteLength - this.position / 4 : length;
      var arr = new Uint32Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readUint16Array = function(length, e) {
      length = length == null ? this.byteLength - this.position / 2 : length;
      var arr = new Uint16Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readUint8Array = function(length) {
      length = length == null ? this.byteLength - this.position : length;
      var arr = new Uint8Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readFloat64Array = function(length, e) {
      length = length == null ? this.byteLength - this.position / 8 : length;
      var arr = new Float64Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.readFloat32Array = function(length, e) {
      length = length == null ? this.byteLength - this.position / 4 : length;
      var arr = new Float32Array(length);
      DataStream.memcpy(arr.buffer, 0, this.buffer, this.byteOffset + this.position, length * arr.BYTES_PER_ELEMENT);
      DataStream.arrayToNative(arr, e == null ? this.endianness : e);
      this.position += arr.byteLength;
      return arr;
    };
    DataStream.prototype.writeInt32Array = function(arr, e) {
      this._realloc(arr.length * 4);
      if (arr instanceof Int32Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapInt32Array(arr.length, e);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeInt32(arr[i], e);
        }
      }
    };
    DataStream.prototype.writeInt16Array = function(arr, e) {
      this._realloc(arr.length * 2);
      if (arr instanceof Int16Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapInt16Array(arr.length, e);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeInt16(arr[i], e);
        }
      }
    };
    DataStream.prototype.writeInt8Array = function(arr) {
      this._realloc(arr.length * 1);
      if (arr instanceof Int8Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapInt8Array(arr.length);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeInt8(arr[i]);
        }
      }
    };
    DataStream.prototype.writeUint32Array = function(arr, e) {
      this._realloc(arr.length * 4);
      if (arr instanceof Uint32Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapUint32Array(arr.length, e);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeUint32(arr[i], e);
        }
      }
    };
    DataStream.prototype.writeUint16Array = function(arr, e) {
      this._realloc(arr.length * 2);
      if (arr instanceof Uint16Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapUint16Array(arr.length, e);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeUint16(arr[i], e);
        }
      }
    };
    DataStream.prototype.writeUint8Array = function(arr) {
      this._realloc(arr.length * 1);
      if (arr instanceof Uint8Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapUint8Array(arr.length);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeUint8(arr[i]);
        }
      }
    };
    DataStream.prototype.writeFloat64Array = function(arr, e) {
      this._realloc(arr.length * 8);
      if (arr instanceof Float64Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapFloat64Array(arr.length, e);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeFloat64(arr[i], e);
        }
      }
    };
    DataStream.prototype.writeFloat32Array = function(arr, e) {
      this._realloc(arr.length * 4);
      if (arr instanceof Float32Array && this.byteOffset + this.position % arr.BYTES_PER_ELEMENT == 0) {
        DataStream.memcpy(this._buffer, this.byteOffset + this.position, arr.buffer, 0, arr.byteLength);
        this.mapFloat32Array(arr.length, e);
      } else {
        for (var i = 0; i < arr.length; i++) {
          this.writeFloat32(arr[i], e);
        }
      }
    };
    DataStream.prototype.readInt32 = function(e) {
      var v = this._dataView.getInt32(this.position, e == null ? this.endianness : e);
      this.position += 4;
      return v;
    };
    DataStream.prototype.readInt = function(offset) {
      this.seek(offset);
      return this.readInt32();
    };
    DataStream.prototype.readInt16 = function(e) {
      var v = this._dataView.getInt16(this.position, e == null ? this.endianness : e);
      this.position += 2;
      return v;
    };
    DataStream.prototype.readShort = function(offset) {
      this.seek(offset);
      return this.readInt16();
    };
    DataStream.prototype.readInt8 = function() {
      var v = this._dataView.getInt8(this.position);
      this.position += 1;
      return v;
    };
    DataStream.prototype.readByte = function(offset) {
      this.seek(offset);
      return this.readInt8();
    };
    DataStream.prototype.readUint32 = function(e) {
      var v = this._dataView.getUint32(this.position, e == null ? this.endianness : e);
      this.position += 4;
      return v;
    };
    DataStream.prototype.readUint16 = function(e) {
      var v = this._dataView.getUint16(this.position, e == null ? this.endianness : e);
      this.position += 2;
      return v;
    };
    DataStream.prototype.readUint8 = function() {
      var v = this._dataView.getUint8(this.position);
      this.position += 1;
      return v;
    };
    DataStream.prototype.readFloat32 = function(e) {
      var v = this._dataView.getFloat32(this.position, e == null ? this.endianness : e);
      this.position += 4;
      return v;
    };
    DataStream.prototype.readFloat64 = function(e) {
      var v = this._dataView.getFloat64(this.position, e == null ? this.endianness : e);
      this.position += 8;
      return v;
    };
    DataStream.prototype.writeInt32 = function(v, e) {
      this._realloc(4);
      this._dataView.setInt32(this.position, v, e == null ? this.endianness : e);
      this.position += 4;
    };
    DataStream.prototype.writeInt16 = function(v, e) {
      this._realloc(2);
      this._dataView.setInt16(this.position, v, e == null ? this.endianness : e);
      this.position += 2;
    };
    DataStream.prototype.writeInt8 = function(v) {
      this._realloc(1);
      this._dataView.setInt8(this.position, v);
      this.position += 1;
    };
    DataStream.prototype.writeUint32 = function(v, e) {
      this._realloc(4);
      this._dataView.setUint32(this.position, v, e == null ? this.endianness : e);
      this.position += 4;
    };
    DataStream.prototype.writeUint16 = function(v, e) {
      this._realloc(2);
      this._dataView.setUint16(this.position, v, e == null ? this.endianness : e);
      this.position += 2;
    };
    DataStream.prototype.writeUint8 = function(v) {
      this._realloc(1);
      this._dataView.setUint8(this.position, v);
      this.position += 1;
    };
    DataStream.prototype.writeFloat32 = function(v, e) {
      this._realloc(4);
      this._dataView.setFloat32(this.position, v, e == null ? this.endianness : e);
      this.position += 4;
    };
    DataStream.prototype.writeFloat64 = function(v, e) {
      this._realloc(8);
      this._dataView.setFloat64(this.position, v, e == null ? this.endianness : e);
      this.position += 8;
    };
    DataStream.endianness = new Int8Array(new Int16Array([1]).buffer)[0] > 0;
    DataStream.memcpy = function(dst, dstOffset, src, srcOffset, byteLength) {
      var dstU8 = new Uint8Array(dst, dstOffset, byteLength);
      var srcU8 = new Uint8Array(src, srcOffset, byteLength);
      dstU8.set(srcU8);
    };
    DataStream.arrayToNative = function(array, arrayIsLittleEndian) {
      if (arrayIsLittleEndian == this.endianness) {
        return array;
      } else {
        return this.flipArrayEndianness(array);
      }
    };
    DataStream.nativeToEndian = function(array, littleEndian) {
      if (this.endianness == littleEndian) {
        return array;
      } else {
        return this.flipArrayEndianness(array);
      }
    };
    DataStream.flipArrayEndianness = function(array) {
      var u8 = new Uint8Array(array.buffer, array.byteOffset, array.byteLength);
      for (var i = 0; i < array.byteLength; i += array.BYTES_PER_ELEMENT) {
        for (var j = i + array.BYTES_PER_ELEMENT - 1, k = i; j > k; j--, k++) {
          var tmp = u8[k];
          u8[k] = u8[j];
          u8[j] = tmp;
        }
      }
      return array;
    };
    DataStream.createStringFromArray = function(array) {
      var str = "";
      for (var i = 0; i < array.length; i++) {
        str += String.fromCharCode(array[i]);
      }
      return str;
    };
    DataStream.prototype.failurePosition = 0;
    DataStream.prototype.readStruct = function(structDefinition) {
      var struct = {}, t, v, n;
      var p = this.position;
      for (var i = 0; i < structDefinition.length; i += 2) {
        t = structDefinition[i + 1];
        v = this.readType(t, struct);
        if (v == null) {
          if (this.failurePosition == 0) {
            this.failurePosition = this.position;
          }
          this.position = p;
          return null;
        }
        struct[structDefinition[i]] = v;
      }
      return struct;
    };
    DataStream.prototype.readUCS2String = function(length, endianness) {
      return DataStream.createStringFromArray(this.readUint16Array(length, endianness));
    };
    DataStream.prototype.readStringAt = function(offset, length) {
      this.seek(offset);
      return this.readUCS2String(length);
    };
    DataStream.prototype.writeUCS2String = function(str, endianness, lengthOverride) {
      if (lengthOverride == null) {
        lengthOverride = str.length;
      }
      for (var i = 0; i < str.length && i < lengthOverride; i++) {
        this.writeUint16(str.charCodeAt(i), endianness);
      }
      for (; i < lengthOverride; i++) {
        this.writeUint16(0);
      }
    };
    DataStream.prototype.readString = function(length, encoding) {
      if (encoding == null || encoding == "ASCII") {
        return DataStream.createStringFromArray(this.mapUint8Array(length == null ? this.byteLength - this.position : length));
      } else {
        return new TextDecoder(encoding).decode(this.mapUint8Array(length));
      }
    };
    DataStream.prototype.writeString = function(s, encoding, length) {
      if (encoding == null || encoding == "ASCII") {
        if (length != null) {
          var i = 0;
          var len = Math.min(s.length, length);
          for (i = 0; i < len; i++) {
            this.writeUint8(s.charCodeAt(i));
          }
          for (; i < length; i++) {
            this.writeUint8(0);
          }
        } else {
          for (var i = 0; i < s.length; i++) {
            this.writeUint8(s.charCodeAt(i));
          }
        }
      } else {
        this.writeUint8Array(new TextEncoder(encoding).encode(s.substring(0, length)));
      }
    };
    DataStream.prototype.readCString = function(length) {
      var blen = this.byteLength - this.position;
      var u8 = new Uint8Array(this._buffer, this._byteOffset + this.position);
      var len = blen;
      if (length != null) {
        len = Math.min(length, blen);
      }
      for (var i = 0; i < len && u8[i] != 0; i++) {
      }
      var s = DataStream.createStringFromArray(this.mapUint8Array(i));
      if (length != null) {
        this.position += len - i;
      } else if (i != blen) {
        this.position += 1;
      }
      return s;
    };
    DataStream.prototype.writeCString = function(s, length) {
      if (length != null) {
        var i = 0;
        var len = Math.min(s.length, length);
        for (i = 0; i < len; i++) {
          this.writeUint8(s.charCodeAt(i));
        }
        for (; i < length; i++) {
          this.writeUint8(0);
        }
      } else {
        for (var i = 0; i < s.length; i++) {
          this.writeUint8(s.charCodeAt(i));
        }
        this.writeUint8(0);
      }
    };
    DataStream.prototype.readType = function(t, struct) {
      if (typeof t == "function") {
        return t(this, struct);
      } else if ((typeof t === "undefined" ? "undefined" : _typeof(t)) == "object" && !(t instanceof Array)) {
        return t.get(this, struct);
      } else if (t instanceof Array && t.length != 3) {
        return this.readStruct(t, struct);
      }
      var v = null;
      var lengthOverride = null;
      var charset = "ASCII";
      var pos = this.position;
      var len;
      if (typeof t == "string" && /:/.test(t)) {
        var tp = t.split(":");
        t = tp[0];
        len = tp[1];
        if (struct[len] != null) {
          lengthOverride = parseInt(struct[len]);
        } else {
          lengthOverride = parseInt(tp[1]);
        }
      }
      if (typeof t == "string" && /,/.test(t)) {
        var tp = t.split(",");
        t = tp[0];
        charset = parseInt(tp[1]);
      }
      switch (t) {
        case "uint8":
          v = this.readUint8();
          break;
        case "int8":
          v = this.readInt8();
          break;
        case "uint16":
          v = this.readUint16(this.endianness);
          break;
        case "int16":
          v = this.readInt16(this.endianness);
          break;
        case "uint32":
          v = this.readUint32(this.endianness);
          break;
        case "int32":
          v = this.readInt32(this.endianness);
          break;
        case "float32":
          v = this.readFloat32(this.endianness);
          break;
        case "float64":
          v = this.readFloat64(this.endianness);
          break;
        case "uint16be":
          v = this.readUint16(DataStream.BIG_ENDIAN);
          break;
        case "int16be":
          v = this.readInt16(DataStream.BIG_ENDIAN);
          break;
        case "uint32be":
          v = this.readUint32(DataStream.BIG_ENDIAN);
          break;
        case "int32be":
          v = this.readInt32(DataStream.BIG_ENDIAN);
          break;
        case "float32be":
          v = this.readFloat32(DataStream.BIG_ENDIAN);
          break;
        case "float64be":
          v = this.readFloat64(DataStream.BIG_ENDIAN);
          break;
        case "uint16le":
          v = this.readUint16(DataStream.LITTLE_ENDIAN);
          break;
        case "int16le":
          v = this.readInt16(DataStream.LITTLE_ENDIAN);
          break;
        case "uint32le":
          v = this.readUint32(DataStream.LITTLE_ENDIAN);
          break;
        case "int32le":
          v = this.readInt32(DataStream.LITTLE_ENDIAN);
          break;
        case "float32le":
          v = this.readFloat32(DataStream.LITTLE_ENDIAN);
          break;
        case "float64le":
          v = this.readFloat64(DataStream.LITTLE_ENDIAN);
          break;
        case "cstring":
          v = this.readCString(lengthOverride);
          break;
        case "string":
          v = this.readString(lengthOverride, charset);
          break;
        case "u16string":
          v = this.readUCS2String(lengthOverride, this.endianness);
          break;
        case "u16stringle":
          v = this.readUCS2String(lengthOverride, DataStream.LITTLE_ENDIAN);
          break;
        case "u16stringbe":
          v = this.readUCS2String(lengthOverride, DataStream.BIG_ENDIAN);
          break;
        default:
          if (t.length == 3) {
            var ta = t[1];
            var len = t[2];
            var length = 0;
            if (typeof len == "function") {
              length = len(struct, this, t);
            } else if (typeof len == "string" && struct[len] != null) {
              length = parseInt(struct[len]);
            } else {
              length = parseInt(len);
            }
            if (typeof ta == "string") {
              var tap = ta.replace(/(le|be)$/, "");
              var endianness = null;
              if (/le$/.test(ta)) {
                endianness = DataStream.LITTLE_ENDIAN;
              } else if (/be$/.test(ta)) {
                endianness = DataStream.BIG_ENDIAN;
              }
              if (len == "*") {
                length = null;
              }
              switch (tap) {
                case "uint8":
                  v = this.readUint8Array(length);
                  break;
                case "uint16":
                  v = this.readUint16Array(length, endianness);
                  break;
                case "uint32":
                  v = this.readUint32Array(length, endianness);
                  break;
                case "int8":
                  v = this.readInt8Array(length);
                  break;
                case "int16":
                  v = this.readInt16Array(length, endianness);
                  break;
                case "int32":
                  v = this.readInt32Array(length, endianness);
                  break;
                case "float32":
                  v = this.readFloat32Array(length, endianness);
                  break;
                case "float64":
                  v = this.readFloat64Array(length, endianness);
                  break;
                case "cstring":
                case "utf16string":
                case "string":
                  if (length == null) {
                    v = [];
                    while (!this.isEof()) {
                      var u = this.readType(ta, struct);
                      if (u == null) break;
                      v.push(u);
                    }
                  } else {
                    v = new Array(length);
                    for (var i = 0; i < length; i++) {
                      v[i] = this.readType(ta, struct);
                    }
                  }
                  break;
              }
            } else {
              if (len == "*") {
                v = [];
                this.buffer;
                while (true) {
                  var p = this.position;
                  try {
                    var o = this.readType(ta, struct);
                    if (o == null) {
                      this.position = p;
                      break;
                    }
                    v.push(o);
                  } catch (e) {
                    this.position = p;
                    break;
                  }
                }
              } else {
                v = new Array(length);
                for (var i = 0; i < length; i++) {
                  var u = this.readType(ta, struct);
                  if (u == null) return null;
                  v[i] = u;
                }
              }
            }
            break;
          }
      }
      if (lengthOverride != null) {
        this.position = pos + lengthOverride;
      }
      return v;
    };
    DataStream.prototype.writeStruct = function(structDefinition, struct) {
      for (var i = 0; i < structDefinition.length; i += 2) {
        var t = structDefinition[i + 1];
        this.writeType(t, struct[structDefinition[i]], struct);
      }
    };
    DataStream.prototype.writeType = function(t, v, struct) {
      if (typeof t == "function") {
        return t(this, v);
      } else if ((typeof t === "undefined" ? "undefined" : _typeof(t)) == "object" && !(t instanceof Array)) {
        return t.set(this, v, struct);
      }
      var lengthOverride = null;
      var charset = "ASCII";
      var pos = this.position;
      if (typeof t == "string" && /:/.test(t)) {
        var tp = t.split(":");
        t = tp[0];
        lengthOverride = parseInt(tp[1]);
      }
      if (typeof t == "string" && /,/.test(t)) {
        var tp = t.split(",");
        t = tp[0];
        charset = parseInt(tp[1]);
      }
      switch (t) {
        case "uint8":
          this.writeUint8(v);
          break;
        case "int8":
          this.writeInt8(v);
          break;
        case "uint16":
          this.writeUint16(v, this.endianness);
          break;
        case "int16":
          this.writeInt16(v, this.endianness);
          break;
        case "uint32":
          this.writeUint32(v, this.endianness);
          break;
        case "int32":
          this.writeInt32(v, this.endianness);
          break;
        case "float32":
          this.writeFloat32(v, this.endianness);
          break;
        case "float64":
          this.writeFloat64(v, this.endianness);
          break;
        case "uint16be":
          this.writeUint16(v, DataStream.BIG_ENDIAN);
          break;
        case "int16be":
          this.writeInt16(v, DataStream.BIG_ENDIAN);
          break;
        case "uint32be":
          this.writeUint32(v, DataStream.BIG_ENDIAN);
          break;
        case "int32be":
          this.writeInt32(v, DataStream.BIG_ENDIAN);
          break;
        case "float32be":
          this.writeFloat32(v, DataStream.BIG_ENDIAN);
          break;
        case "float64be":
          this.writeFloat64(v, DataStream.BIG_ENDIAN);
          break;
        case "uint16le":
          this.writeUint16(v, DataStream.LITTLE_ENDIAN);
          break;
        case "int16le":
          this.writeInt16(v, DataStream.LITTLE_ENDIAN);
          break;
        case "uint32le":
          this.writeUint32(v, DataStream.LITTLE_ENDIAN);
          break;
        case "int32le":
          this.writeInt32(v, DataStream.LITTLE_ENDIAN);
          break;
        case "float32le":
          this.writeFloat32(v, DataStream.LITTLE_ENDIAN);
          break;
        case "float64le":
          this.writeFloat64(v, DataStream.LITTLE_ENDIAN);
          break;
        case "cstring":
          this.writeCString(v, lengthOverride);
          break;
        case "string":
          this.writeString(v, charset, lengthOverride);
          break;
        case "u16string":
          this.writeUCS2String(v, this.endianness, lengthOverride);
          break;
        case "u16stringle":
          this.writeUCS2String(v, DataStream.LITTLE_ENDIAN, lengthOverride);
          break;
        case "u16stringbe":
          this.writeUCS2String(v, DataStream.BIG_ENDIAN, lengthOverride);
          break;
        default:
          if (t.length == 3) {
            var ta = t[1];
            for (var i = 0; i < v.length; i++) {
              this.writeType(ta, v[i]);
            }
            break;
          } else {
            this.writeStruct(t, v);
            break;
          }
      }
      if (lengthOverride != null) {
        this.position = pos;
        this._realloc(lengthOverride);
        this.position = pos + lengthOverride;
      }
    };
    if (typeof define === "function" && define.amd) {
      define("DataStream", [], function() {
        return DataStream;
      });
    }
    if ((typeof module === "undefined" ? "undefined" : _typeof(module)) === "object" && module && module.exports) {
      module.exports = DataStream;
    }
  }
});

// package/lib/MsgReader.js
var require_MsgReader = __commonJS({
  "package/lib/MsgReader.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", {
      value: true
    });
    var _createClass = /* @__PURE__ */ (function() {
      function defineProperties(target, props) {
        for (var i = 0; i < props.length; i++) {
          var descriptor = props[i];
          descriptor.enumerable = descriptor.enumerable || false;
          descriptor.configurable = true;
          if ("value" in descriptor) descriptor.writable = true;
          Object.defineProperty(target, descriptor.key, descriptor);
        }
      }
      return function(Constructor, protoProps, staticProps) {
        if (protoProps) defineProperties(Constructor.prototype, protoProps);
        if (staticProps) defineProperties(Constructor, staticProps);
        return Constructor;
      };
    })();
    var _utils = require_utils();
    var _const = require_const();
    var _const2 = _interopRequireDefault(_const);
    var _DataStream = require_DataStream();
    var _DataStream2 = _interopRequireDefault(_DataStream);
    function _interopRequireDefault(obj) {
      return obj && obj.__esModule ? obj : { default: obj };
    }
    function _classCallCheck(instance, Constructor) {
      if (!(instance instanceof Constructor)) {
        throw new TypeError("Cannot call a class as a function");
      }
    }
    function isMSGFile(ds) {
      ds.seek(0);
      return (0, _utils.arraysEqual)(_const2.default.FILE_HEADER, ds.readInt8Array(_const2.default.FILE_HEADER.length));
    }
    function getBlockOffsetAt(msgData, offset) {
      return (offset + 1) * msgData.bigBlockSize;
    }
    function getBlockAt(ds, msgData, offset) {
      var startOffset = getBlockOffsetAt(msgData, offset);
      ds.seek(startOffset);
      return ds.readInt32Array(msgData.bigBlockLength);
    }
    function getNextBlockInner(ds, msgData, offset, blockOffsetData) {
      var currentBlock = Math.floor(offset / msgData.bigBlockLength);
      var currentBlockIndex = offset % msgData.bigBlockLength;
      var startBlockOffset = blockOffsetData[currentBlock];
      return getBlockAt(ds, msgData, startBlockOffset)[currentBlockIndex];
    }
    function getNextBlock(ds, msgData, offset) {
      return getNextBlockInner(ds, msgData, offset, msgData.batData);
    }
    function getNextBlockSmall(ds, msgData, offset) {
      return getNextBlockInner(ds, msgData, offset, msgData.sbatData);
    }
    function parseMsgData(ds) {
      var msgData = headerData(ds);
      msgData.batData = batData(ds, msgData);
      msgData.sbatData = sbatData(ds, msgData);
      if (msgData.xbatCount > 0) {
        xbatData(ds, msgData);
      }
      msgData.propertyData = propertyData(ds, msgData);
      msgData.fieldsData = fieldsData(ds, msgData);
      return msgData;
    }
    function headerData(ds) {
      var headerData2 = {};
      headerData2.bigBlockSize = ds.readByte(
        /*const position*/
        30
      ) == _const2.default.MSG.L_BIG_BLOCK_MARK ? _const2.default.MSG.L_BIG_BLOCK_SIZE : _const2.default.MSG.S_BIG_BLOCK_SIZE;
      headerData2.bigBlockLength = headerData2.bigBlockSize / 4;
      headerData2.xBlockLength = headerData2.bigBlockLength - 1;
      headerData2.batCount = ds.readInt(_const2.default.MSG.HEADER.BAT_COUNT_OFFSET);
      headerData2.propertyStart = ds.readInt(_const2.default.MSG.HEADER.PROPERTY_START_OFFSET);
      headerData2.sbatStart = ds.readInt(_const2.default.MSG.HEADER.SBAT_START_OFFSET);
      headerData2.sbatCount = ds.readInt(_const2.default.MSG.HEADER.SBAT_COUNT_OFFSET);
      headerData2.xbatStart = ds.readInt(_const2.default.MSG.HEADER.XBAT_START_OFFSET);
      headerData2.xbatCount = ds.readInt(_const2.default.MSG.HEADER.XBAT_COUNT_OFFSET);
      return headerData2;
    }
    function batCountInHeader(msgData) {
      var maxBatsInHeader = (_const2.default.MSG.S_BIG_BLOCK_SIZE - _const2.default.MSG.HEADER.BAT_START_OFFSET) / 4;
      return Math.min(msgData.batCount, maxBatsInHeader);
    }
    function batData(ds, msgData) {
      var result = new Array(batCountInHeader(msgData));
      ds.seek(_const2.default.MSG.HEADER.BAT_START_OFFSET);
      for (var i = 0; i < result.length; i++) {
        result[i] = ds.readInt32();
      }
      return result;
    }
    function sbatData(ds, msgData) {
      var result = [];
      var startIndex = msgData.sbatStart;
      for (var i = 0; i < msgData.sbatCount && startIndex != _const2.default.MSG.END_OF_CHAIN; i++) {
        result.push(startIndex);
        startIndex = getNextBlock(ds, msgData, startIndex);
      }
      return result;
    }
    function xbatData(ds, msgData) {
      var batCount = batCountInHeader(msgData);
      var batCountTotal = msgData.batCount;
      var remainingBlocks = batCountTotal - batCount;
      var nextBlockAt = msgData.xbatStart;
      for (var i = 0; i < msgData.xbatCount; i++) {
        var xBatBlock = getBlockAt(ds, msgData, nextBlockAt);
        nextBlockAt = xBatBlock[msgData.xBlockLength];
        var blocksToProcess = Math.min(remainingBlocks, msgData.xBlockLength);
        for (var j = 0; j < blocksToProcess; j++) {
          var blockStartAt = xBatBlock[j];
          if (blockStartAt == _const2.default.MSG.UNUSED_BLOCK || blockStartAt == _const2.default.MSG.END_OF_CHAIN) {
            break;
          }
          msgData.batData.push(blockStartAt);
        }
        remainingBlocks -= blocksToProcess;
      }
    }
    function propertyData(ds, msgData) {
      var props = [];
      var currentOffset = msgData.propertyStart;
      while (currentOffset != _const2.default.MSG.END_OF_CHAIN) {
        convertBlockToProperties(ds, msgData, currentOffset, props);
        currentOffset = getNextBlock(ds, msgData, currentOffset);
      }
      createPropertyHierarchy(
        props,
        /*property with index 0 (zero) always as root*/
        props[0]
      );
      return props;
    }
    function convertName(ds, offset) {
      var nameLength = ds.readShort(offset + _const2.default.MSG.PROP.NAME_SIZE_OFFSET);
      if (nameLength < 1) {
        return "";
      } else {
        return ds.readStringAt(offset, nameLength / 2);
      }
    }
    function convertProperty(ds, index, offset) {
      return {
        index,
        type: ds.readByte(offset + _const2.default.MSG.PROP.TYPE_OFFSET),
        name: convertName(ds, offset),
        // hierarchy
        previousProperty: ds.readInt(offset + _const2.default.MSG.PROP.PREVIOUS_PROPERTY_OFFSET),
        nextProperty: ds.readInt(offset + _const2.default.MSG.PROP.NEXT_PROPERTY_OFFSET),
        childProperty: ds.readInt(offset + _const2.default.MSG.PROP.CHILD_PROPERTY_OFFSET),
        // data offset
        startBlock: ds.readInt(offset + _const2.default.MSG.PROP.START_BLOCK_OFFSET),
        sizeBlock: ds.readInt(offset + _const2.default.MSG.PROP.SIZE_OFFSET)
      };
    }
    function convertBlockToProperties(ds, msgData, propertyBlockOffset, props) {
      var propertyCount = msgData.bigBlockSize / _const2.default.MSG.PROP.PROPERTY_SIZE;
      var propertyOffset = getBlockOffsetAt(msgData, propertyBlockOffset);
      for (var i = 0; i < propertyCount; i++) {
        var propertyType = ds.readByte(propertyOffset + _const2.default.MSG.PROP.TYPE_OFFSET);
        switch (propertyType) {
          case _const2.default.MSG.PROP.TYPE_ENUM.ROOT:
          case _const2.default.MSG.PROP.TYPE_ENUM.DIRECTORY:
          case _const2.default.MSG.PROP.TYPE_ENUM.DOCUMENT:
            props.push(convertProperty(ds, props.length, propertyOffset));
            break;
          default:
            props.push(null);
        }
        propertyOffset += _const2.default.MSG.PROP.PROPERTY_SIZE;
      }
    }
    function createPropertyHierarchy(props, nodeProperty) {
      if (nodeProperty.childProperty == _const2.default.MSG.PROP.NO_INDEX) {
        return;
      }
      nodeProperty.children = [];
      var children = [nodeProperty.childProperty];
      while (children.length != 0) {
        var currentIndex = children.shift();
        var current = props[currentIndex];
        if (current == null) {
          continue;
        }
        nodeProperty.children.push(currentIndex);
        if (current.type == _const2.default.MSG.PROP.TYPE_ENUM.DIRECTORY) {
          createPropertyHierarchy(props, current);
        }
        if (current.previousProperty != _const2.default.MSG.PROP.NO_INDEX) {
          children.push(current.previousProperty);
        }
        if (current.nextProperty != _const2.default.MSG.PROP.NO_INDEX) {
          children.push(current.nextProperty);
        }
      }
    }
    function fieldsData(ds, msgData) {
      var fields = {
        attachments: [],
        recipients: []
      };
      fieldsDataDir(ds, msgData, msgData.propertyData[0], fields);
      return fields;
    }
    function fieldsDataDir(ds, msgData, dirProperty, fields) {
      if (dirProperty.children && dirProperty.children.length > 0) {
        for (var i = 0; i < dirProperty.children.length; i++) {
          var childProperty = msgData.propertyData[dirProperty.children[i]];
          if (childProperty.type == _const2.default.MSG.PROP.TYPE_ENUM.DIRECTORY) {
            fieldsDataDirInner(ds, msgData, childProperty, fields);
          } else if (childProperty.type == _const2.default.MSG.PROP.TYPE_ENUM.DOCUMENT && childProperty.name.indexOf(_const2.default.MSG.FIELD.PREFIX.DOCUMENT) == 0) {
            fieldsDataDocument(ds, msgData, childProperty, fields);
          }
        }
      }
    }
    function fieldsDataDirInner(ds, msgData, dirProperty, fields) {
      if (dirProperty.name.indexOf(_const2.default.MSG.FIELD.PREFIX.ATTACHMENT) == 0) {
        var attachmentField = {};
        fields.attachments.push(attachmentField);
        fieldsDataDir(ds, msgData, dirProperty, attachmentField);
      } else if (dirProperty.name.indexOf(_const2.default.MSG.FIELD.PREFIX.RECIPIENT) == 0) {
        var recipientField = {};
        fields.recipients.push(recipientField);
        fieldsDataDir(ds, msgData, dirProperty, recipientField);
      } else {
        var childFieldType = getFieldType(dirProperty);
        if (childFieldType != _const2.default.MSG.FIELD.DIR_TYPE.INNER_MSG) {
          fieldsDataDir(ds, msgData, dirProperty, fields);
        } else {
          fields.innerMsgContent = true;
        }
      }
    }
    function fieldsDataDocument(ds, msgData, documentProperty, fields) {
      var value = documentProperty.name.substring(12).toLowerCase();
      var fieldClass = value.substring(0, 4);
      var fieldType = value.substring(4, 8);
      var fieldName = _const2.default.MSG.FIELD.NAME_MAPPING[fieldClass];
      if (fieldName) {
        fields[fieldName] = getFieldValue(ds, msgData, documentProperty, fieldType);
      }
      if (fieldClass == _const2.default.MSG.FIELD.CLASS_MAPPING.ATTACHMENT_DATA) {
        fields["dataId"] = documentProperty.index;
        fields["contentLength"] = documentProperty.sizeBlock;
      }
    }
    function getFieldType(fieldProperty) {
      var value = fieldProperty.name.substring(12).toLowerCase();
      return value.substring(4, 8);
    }
    var extractorFieldValue = {
      sbat: {
        "extractor": function extractDataViaSbat(ds, msgData, fieldProperty, dataTypeExtractor) {
          var chain = getChainByBlockSmall(ds, msgData, fieldProperty);
          if (chain.length == 1) {
            return readDataByBlockSmall(ds, msgData, fieldProperty.startBlock, fieldProperty.sizeBlock, dataTypeExtractor);
          } else if (chain.length > 1) {
            return readChainDataByBlockSmall(ds, msgData, fieldProperty, chain, dataTypeExtractor);
          }
          return null;
        },
        dataType: {
          "string": function extractBatString(ds, msgData, blockStartOffset, bigBlockOffset, blockSize) {
            ds.seek(blockStartOffset + bigBlockOffset);
            return ds.readString(blockSize);
          },
          "unicode": function extractBatUnicode(ds, msgData, blockStartOffset, bigBlockOffset, blockSize) {
            ds.seek(blockStartOffset + bigBlockOffset);
            return ds.readUCS2String(blockSize / 2);
          },
          "binary": function extractBatBinary(ds, msgData, blockStartOffset, bigBlockOffset, blockSize) {
            ds.seek(blockStartOffset + bigBlockOffset);
            var toReadLength = Math.min(Math.min(msgData.bigBlockSize - bigBlockOffset, blockSize), _const2.default.MSG.SMALL_BLOCK_SIZE);
            return ds.readUint8Array(toReadLength);
          }
        }
      },
      bat: {
        "extractor": function extractDataViaBat(ds, msgData, fieldProperty, dataTypeExtractor) {
          var offset = getBlockOffsetAt(msgData, fieldProperty.startBlock);
          ds.seek(offset);
          return dataTypeExtractor(ds, fieldProperty);
        },
        dataType: {
          "string": function extractSbatString(ds, fieldProperty) {
            return ds.readString(fieldProperty.sizeBlock);
          },
          "unicode": function extractSbatUnicode(ds, fieldProperty) {
            return ds.readUCS2String(fieldProperty.sizeBlock / 2);
          },
          "binary": function extractSbatBinary(ds, fieldProperty) {
            return ds.readUint8Array(fieldProperty.sizeBlock);
          }
        }
      }
    };
    function readDataByBlockSmall(ds, msgData, startBlock, blockSize, dataTypeExtractor) {
      var byteOffset = startBlock * _const2.default.MSG.SMALL_BLOCK_SIZE;
      var bigBlockNumber = Math.floor(byteOffset / msgData.bigBlockSize);
      var bigBlockOffset = byteOffset % msgData.bigBlockSize;
      var rootProp = msgData.propertyData[0];
      var nextBlock = rootProp.startBlock;
      for (var i = 0; i < bigBlockNumber; i++) {
        nextBlock = getNextBlock(ds, msgData, nextBlock);
      }
      var blockStartOffset = getBlockOffsetAt(msgData, nextBlock);
      return dataTypeExtractor(ds, msgData, blockStartOffset, bigBlockOffset, blockSize);
    }
    function readChainDataByBlockSmall(ds, msgData, fieldProperty, chain, dataTypeExtractor) {
      var resultData = new Int8Array(fieldProperty.sizeBlock);
      for (var i = 0, idx = 0; i < chain.length; i++) {
        var data = readDataByBlockSmall(ds, msgData, chain[i], _const2.default.MSG.SMALL_BLOCK_SIZE, extractorFieldValue.sbat.dataType.binary);
        for (var j = 0; j < data.length; j++) {
          resultData[idx++] = data[j];
        }
      }
      var localDs = new _DataStream2.default(resultData, 0, _DataStream2.default.LITTLE_ENDIAN);
      return dataTypeExtractor(localDs, msgData, 0, 0, fieldProperty.sizeBlock);
    }
    function getChainByBlockSmall(ds, msgData, fieldProperty) {
      var blockChain = [];
      var nextBlockSmall = fieldProperty.startBlock;
      while (nextBlockSmall != _const2.default.MSG.END_OF_CHAIN) {
        blockChain.push(nextBlockSmall);
        nextBlockSmall = getNextBlockSmall(ds, msgData, nextBlockSmall);
      }
      return blockChain;
    }
    function getFieldValue(ds, msgData, fieldProperty, type) {
      var value = null;
      var valueExtractor = fieldProperty.sizeBlock < _const2.default.MSG.BIG_BLOCK_MIN_DOC_SIZE ? extractorFieldValue.sbat : extractorFieldValue.bat;
      var dataTypeExtractor = valueExtractor.dataType[_const2.default.MSG.FIELD.TYPE_MAPPING[type]];
      if (dataTypeExtractor) {
        value = valueExtractor.extractor(ds, msgData, fieldProperty, dataTypeExtractor);
      }
      return value;
    }
    var MsgReader = (function() {
      function MsgReader2(arrayBuffer) {
        _classCallCheck(this, MsgReader2);
        this.ds = new _DataStream2.default(arrayBuffer, 0, _DataStream2.default.LITTLE_ENDIAN);
      }
      _createClass(MsgReader2, [{
        key: "getFileData",
        value: function getFileData() {
          if (!isMSGFile(this.ds)) {
            return { error: "Unsupported file type!" };
          }
          if (this.fileData == null) {
            this.fileData = parseMsgData(this.ds);
          }
          return this.fileData.fieldsData;
        }
        /**
         Reads an attachment content by key/ID
           @return {Object} The attachment for specific attachment key
          */
      }, {
        key: "getAttachment",
        value: function getAttachment(attach) {
          var attachData = typeof attach === "number" ? this.fileData.fieldsData.attachments[attach] : attach;
          var fieldProperty = this.fileData.propertyData[attachData.dataId];
          var fieldData = getFieldValue(this.ds, this.fileData, fieldProperty, getFieldType(fieldProperty));
          return { fileName: attachData.fileName, content: fieldData };
        }
      }]);
      return MsgReader2;
    })();
    exports.default = MsgReader;
  }
});

// package/lib/index.js
var require_index = __commonJS({
  "package/lib/index.js"(exports) {
    Object.defineProperty(exports, "__esModule", {
      value: true
    });
    var _MsgReader = require_MsgReader();
    var _MsgReader2 = _interopRequireDefault(_MsgReader);
    function _interopRequireDefault(obj) {
      return obj && obj.__esModule ? obj : { default: obj };
    }
    exports.default = _MsgReader2.default;
  }
});
export default require_index();
