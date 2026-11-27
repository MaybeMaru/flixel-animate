package animate.internal;

import animate.FlxAnimateFrames.FilterQuality;
import animate.FlxAnimateJson.FrameJson;
import animate.internal.elements.AtlasInstance;
import animate.internal.elements.Element;
import animate.internal.elements.MovieClipInstance;
import animate.internal.elements.SymbolInstance;
import flixel.FlxCamera;
import flixel.FlxG;
import flixel.math.FlxMath;
import flixel.math.FlxMatrix;
import flixel.math.FlxRect;
import flixel.util.FlxColor;
import flixel.util.FlxDestroyUtil;
import openfl.display.BlendMode;
import openfl.filters.BitmapFilter;
import openfl.geom.ColorTransform;
import openfl.media.Sound;
import openfl.utils.Assets;

using StringTools;
using flixel.util.FlxColorTransformUtil;

#if (flixel >= "5.3.0")
import flixel.sound.FlxSound;
#else
import flixel.system.FlxSound;
#end

@:access(animate.FlxAnimateFrames)
@:allow(animate.internal.Layer)
class Frame implements IFlxDestroyable
{
	public var layer(default, null):Null<Layer>;
	public var elements(default, null):Array<Element>;
	public var index:Int;
	public var duration:Int;
	public var name:String;

	public var sound:Null<FlxSound>;
	public var soundSync:String; // "event", "play", "stop", "stream"

	var _soundData:Null<Sound>;

	public var blend:BlendMode;
	public var isColored(default, null):Bool;

	@:noCompletion
	public var transform:ColorTransform;

	@:noCompletion
	public var _transform:ColorTransform;

	public var tween:Tween;

	var drawCommand:AnimateDrawCommand;

	public function new(?layer:Layer)
	{
		this.elements = [];
		this.name = "";
		this.layer = layer;
		this.duration = 1;
		this.index = 0;

		drawCommand = new AnimateDrawCommand();
	}

	/**
	 * Adds an ``Element`` object to the elements list of the frame.
	 * If the frame is masked it will require a redraw.
	 *
	 * @param element Element object to add to the frame. It won't be added if its already part of the list.
	 */
	public function add(element:Element):Void
	{
		if (elements.indexOf(element) != -1)
			return;

		element.parentFrame = this;
		elements.push(element);
		setDirty();
	}

	/**
	 * Insert an ``Element`` object to an index of the elements list of the frame.
	 * If the frame is masked it will require a redraw.
	 *
	 * @param index		Index where to add the element to.
	 * @param element 	Element object to add to the frame. It won't be added if its already part of the list.
	 */
	public function insert(index:Int, element:Element)
	{
		if (elements.indexOf(element) != -1)
			return;

		element.parentFrame = this;
		elements.insert(index, element);
		setDirty();
	}

	/**
	 * Removes an ``Element`` object from the elements list of the frame.
	 * If the frame is masked it will require a redraw.
	 *
	 * @param element Element object to remove from the frame. Won't do anything if it's not part of it.
	 */
	public function remove(element:Element)
	{
		if (elements.indexOf(element) == -1)
			return;

		element.parentFrame = null;
		elements.remove(element);
		setDirty();
	}

	/**
	 * Changes the filters of the movieclip.
	 * Requires the movieclip to be rebaked when called.
	 *
	 * @param filters An array with ``BitmapFilter`` objects to apply to the movieclip.
	 */
	public function setFilters(?filters:Array<BitmapFilter>):Void
	{
		this._filters = filters;
		this._requireBake = (filters != null && filters.length > 0);
		setDirty();
	}

	/**
	 * Clears up the memory from the previously baked frames and
	 * sets the frame ready for a new rebake of masks/filters.
	 */
	public function setDirty()
	{
		if (_requireBake)
		{
			_dirty = true;
		}

		if (_bakedFrames != null)
		{
			_bakedFrames.dispose();
			_bakedFrames = null;
			_bakedIndices = null;
		}

		if (layer != null && layer.timeline != null)
			layer.timeline.parent.setSymbolDirty(layer.timeline.name);
	}

	/**
	 *	Packs and replaces the selected elements from the frame into a new symbol item and instance.
	 *	NOTE: Doesn't include the new symbol item into the texture atlas library/dictionary.
	 *
	 * @param fromIndex Index where to start converting elements from.
	 * @param toIndex 	Index where to stop converting elements from.
	 * @param type 		Optional, type of symbol instance to create (``GRAPHIC``, ``MOVIECLIP``, ``BUTTON``).
	 * @return 			An new symbol instance containing the selected elements.
	 */
	@:access(animate.internal.Layer)
	public function convertToSymbol(fromIndex:Int, toIndex:Int, ?type:ElementType = GRAPHIC):SymbolInstance
	{
		var timeline = new animate.internal.Timeline(null, layer.timeline.parent, "tempSymbol");
		var frame = timeline.addNewLayer().frames[0];

		var elements = this.elements.splice(fromIndex, toIndex - fromIndex);
		for (element in elements)
			frame.add(element);

		var item = new SymbolItem(timeline);
		var instance = item.createInstance(type);
		insert(fromIndex, instance);

		return instance;
	}

	/**
	 * Applies a function to all the elements of the frame.
	 *
	 * @param callback The ``Element->Void`` function to call for all the existing elements.
	 */
	public function forEachElement(callback:Element->Void):Void
	{
		for (element in this.elements)
			callback(element);
	}

	/**
	 * Returns the bounds of the keyframe at a specific index.
	 *
	 * @param frameIndex			The frame index where to calculate the bounds from.
	 * @param rect					Optional, the rectangle used to input the final calculated values.
	 * @param matrix				Optional, the matrix to apply to the bounds calculation.
	 * @param includeFilters		Optional, if to include filtered bounds in the calculation or use the unfilitered ones (true to Flash's bounds).
	 * @return						A ``FlxRect`` with the complete frames's bounds at an index, empty if no elements were found.
	 */
	public function getBounds(frameIndex:Int, ?rect:FlxRect, ?matrix:FlxMatrix, ?includeFilters:Bool = true, ?useCachedBounds:Bool = false):FlxRect
	{
		rect ??= FlxRect.get();
		rect.set();

		// Returns empty bounds if theres no elements in the frame
		if (elements.length <= 0)
		{
			(matrix != null) ? rect.set(matrix.tx, matrix.ty, 0, 0) : rect.set(0, 0, 0, 0);
			return rect;
		}

		var tmpRect = FlxRect.get();

		// Loop through the bounds of each element
		rect = elements[0].getBounds(frameIndex, rect, matrix, includeFilters, useCachedBounds);
		for (i in 1...elements.length)
		{
			tmpRect = elements[i].getBounds(frameIndex, tmpRect, matrix, includeFilters, useCachedBounds);
			rect = Timeline.expandBounds(rect, tmpRect);
		}

		// Calculate masked bounds of the frame
		if (this.layer.layerType == CLIPPED && this.layer.parentLayer != null)
		{
			tmpRect.set();
			var maskerBounds = this.layer.parentLayer.getBounds(frameIndex + this.index, tmpRect, matrix, includeFilters, useCachedBounds);
			Timeline.maskBounds(rect, maskerBounds);
		}

		tmpRect.put();
		return rect;
	}

	public extern overload inline function setColorTransform(rMult:Float = 1, gMult:Float = 1, bMult:Float = 1, aMult:Float = 1, rOffset:Float = 0,
			gOffset:Float = 0, bOffset:Float = 0, aOffset:Float = 0):Void
	{
		_setColorTransform(rMult, gMult, bMult, aMult, rOffset, gOffset, bOffset, aOffset);
	}

	public extern overload inline function setColorTransform(color:FlxColor):Void
	{
		_setColorTransform(color.redFloat, color.greenFloat, color.blueFloat, 1, 0, 0, 0, 0);
	}

	function _setColorTransform(rMult:Float, gMult:Float, bMult:Float, aMult:Float, rOffset:Float, gOffset:Float, bOffset:Float, aOffset:Float)
	{
		if (transform == null)
			transform = new ColorTransform();
		if (_transform == null)
			_transform = new ColorTransform();

		transform.redMultiplier = rMult;
		transform.greenMultiplier = gMult;
		transform.blueMultiplier = bMult;
		transform.alphaMultiplier = aMult;

		transform.redOffset = rOffset;
		transform.greenOffset = gOffset;
		transform.blueOffset = bOffset;
		transform.alphaOffset = aOffset;

		isColored = (transform.hasRGBAMultipliers() || transform.hasRGBAOffsets());
	}

	public inline function iterator()
	{
		return elements.iterator();
	}

	public inline function keyValueIterator()
	{
		return elements.keyValueIterator();
	}

	@:allow(animate.internal.Layer)
	function _loadJson(frame:FrameJson, parent:FlxAnimateFrames):Void
	{
		this.index = frame.I;
		this.duration = frame.DU;
		this.name = frame.N ?? "";
		this.blend = #if flash animate.internal.filters.Blend.fromInt(frame.B); #else frame.B; #end

		var e = frame.E;
		if (e != null)
		{
			for (elementJson in e)
			{
				final element:Element = Element._fromJson(elementJson, parent, this);
				if (element != null)
					this.elements.push(element);
			}
		}

		// Resolve and precache bitmap filters
		var jsonFilters = frame.F;
		if (jsonFilters != null && jsonFilters.length > 0)
		{
			var filters:Array<BitmapFilter> = [];
			for (filter in jsonFilters)
			{
				var bmpFilter:Null<BitmapFilter> = filter.toBitmapFilter();
				if (bmpFilter != null)
					filters.push(bmpFilter);
			}

			this._filters = filters;
			this._dirty = true;
		}

		#if FLX_SOUND_SYSTEM
		var snd = frame.SND;
		if (snd != null)
		{
			soundSync = snd.SNC;

			final soundPath:String = parent.path + '/LIBRARY/' + snd.N;
			if (FlxAnimateAssets.exists(soundPath, SOUND))
			{
				#if (cpp || hl) // Default sound loading has issues with WAV files on native for some reason
				if (soundPath.endsWith(".wav"))
				{
					var bytes = FlxAnimateAssets.getBytes(soundPath);
					var buffer = lime.media.AudioBuffer.fromBytes(bytes);
					_soundData = Sound.fromAudioBuffer(buffer);
				}
				else
				#end
				{
					_soundData = Assets.getSound(soundPath);
				}

				#if (flixel >= "6.2.0")
				sound = FlxG.sound.create(_soundData).setup();
				#else
				sound = FlxG.sound.load(_soundData);
				#end
			}
		}
		#end

		var jsonTween = frame.TWN;
		if (jsonTween != null)
		{
			tween = new Tween(this, jsonTween);
		}

		var jsonColor = frame.C;
		if (jsonColor != null)
		{
			setColorTransform(jsonColor.RM, jsonColor.GM, jsonColor.BM, jsonColor.AM, jsonColor.RO, jsonColor.GO, jsonColor.BO, jsonColor.AO);
		}
	}

	var _dirty:Bool = false;
	var _requireBake:Bool = false;
	var _filters:Array<BitmapFilter> = null;
	var _filterQuality:FilterQuality = FilterQuality.MEDIUM;

	var _bakedFrames:BakedFramesVector;
	var _bakedIndices:Array<Int>;

	function _bakeFrame(frameIndex:Int):Void
	{
		if (layer.parentLayer == null && (_filters == null || _filters.length == 0))
		{
			_dirty = false;
			return;
		}

		// Prepare vector to store baked frames
		if (_bakedFrames == null)
			_bakedFrames = new BakedFramesVector(duration);

		// Prepare indices vector
		// This is used as a way to save on the necessary bitmaps to render a mask
		if (_bakedIndices == null)
		{
			if (this.isSimpleRender())
			{
				_bakedIndices = [];
				for (i in 0...duration)
				{
					// only render the neccesary frame indices
					if (layer.parentLayer != null)
					{
						var frame = layer.parentLayer.getFrameAtIndex(this.index + i);
						if (frame != null)
						{
							// if (frame.isSimpleRender())
							// {
							//	_bakedIndices.push(this.index - frame.index); // TODO: double check and fix this
							// }
							// else
							// {
							_bakedIndices.push(i);
							// }
						}
						else
						{
							_bakedIndices.push(-1);
						}
					}
					else
					{
						_bakedIndices.push(0);
					}
				}
			}
			else
			{
				_bakedIndices = [for (i in 0...duration) i];
			}
		}

		frameIndex = _bakedIndices[frameIndex];
		if (frameIndex == -1 || _bakedFrames[frameIndex] != null)
			return;

		var bakedFrame:Null<AtlasInstance> = FilterRenderer.bakeFrame(this, frameIndex + this.index, layer);
		if (bakedFrame == null)
			return;

		bakedFrame.parentFrame = this;
		_bakedFrames[frameIndex] = bakedFrame;

		if (bakedFrame.frame == null || bakedFrame.frame.frame.isEmpty)
			bakedFrame.visible = false;

		// All frames have been baked
		if (_dirty && _bakedFrames.isFull())
			_dirty = false;
	}

	private function isSimpleRender():Bool
	{
		for (element in elements)
		{
			if (element is SymbolInstance)
			{
				if (!element.toSymbolInstance().isSimpleSymbol())
					return false;
			}
		}
		return true;
	}

	@:allow(animate.internal.Timeline)
	private function signalFrameChange(frameIndex:Int, animation:FlxAnimateController):Void
	{
		final isKeyFrame:Bool = (index == frameIndex);

		if (isKeyFrame)
		{
			if (name.length > 0)
				animation.onFrameLabel.dispatch(name);
		}

		#if FLX_SOUND_SYSTEM
		if (sound != null)
		{
			// if (animation.curAnim != null && animation.curAnim.paused) {
			// pause the sound too maybe?
			// }

			switch (soundSync)
			{
				case "event":
					if (isKeyFrame)
						FlxG.sound.play(_soundData);

				case "stop":
					sound.stop();
				case "start":
					if (isKeyFrame)
						sound.play(true);
				case "stream":
					if (isKeyFrame)
						sound.play(true);

					var streamTime = (frameIndex - index) * (1 / animation.curAnim.frameRate) * 1000;
					var streamDiff = Math.abs(streamTime - sound.time);
					if (streamDiff >= 50)
						sound.time = streamTime;
			}
		}
		#end
	}

	@:allow(animate.internal.elements.SymbolInstance)
	@:allow(animate.internal.FilterRenderer)
	@:allow(animate.internal.Timeline)
	@:allow(animate.internal.filters.Blend)
	@:allow(animate.internal.elements.AtlasInstance)
	@:allow(animate.internal.AnimateDrawCommand)
	private static var __isDirtyCall:Bool = false;

	public function draw(camera:FlxCamera, currentFrame:Int, parentMatrix:FlxMatrix, ?command:AnimateDrawCommand)
	{
		drawCommand.copyFrom(command);
		command = drawCommand;
		command.prepareFrameCommand(this);

		if (!command.isVisible())
		{
			return;
		}

		if (_dirty)
		{
			if (layer != null)
				_bakeFrame(currentFrame - this.index);
		}

		if (_bakedFrames != null)
		{
			var bakedIndex = _bakedIndices[currentFrame - this.index];
			if (bakedIndex == -1)
				return;

			var bakedFrame = _bakedFrames[bakedIndex];
			if (bakedFrame != null)
			{
				if (bakedFrame.visible)
					bakedFrame.draw(camera, currentFrame, this.index, parentMatrix, command);
				return;
			}
		}

		if (tween != null)
			tween.drawTransform(camera, currentFrame, parentMatrix, command);
		else
			_drawElements(camera, currentFrame, parentMatrix, command);
	}

	@:allow(animate.internal.FilterRenderer)
	inline function _drawElements(camera:FlxCamera, currentFrame:Int, parentMatrix:FlxMatrix, ?command:AnimateDrawCommand)
	{
		for (element in elements)
		{
			if (element.visible)
				element.draw(camera, currentFrame, this.index, parentMatrix, command);
		}
	}

	public function destroy():Void
	{
		elements = FlxDestroyUtil.destroyArray(elements);
		sound = FlxDestroyUtil.destroy(sound);
		drawCommand = FlxDestroyUtil.destroy(drawCommand);
		_soundData = null;
		layer = null;

		if (_bakedFrames != null)
		{
			_bakedFrames.dispose();
			_bakedFrames = null;
		}
	}

	public function toString():String
	{
		return '{name: "$name", index: $index, duration: $duration}';
	}
}
